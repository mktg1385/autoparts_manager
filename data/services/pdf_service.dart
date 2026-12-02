import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;

import '../../core/utils/format_utils.dart';
import '../models/customer.dart';
import '../models/invoice.dart';
import '../repositories/settings_repository.dart';

// ---- تنظیمات قابل تغییر ----

/// true = اعداد فارسی (۱۲۳)، false = اعداد انگلیسی (123)
const bool _persianDigits = true;

/// کیفیت تصویر هر صفحه. ۳ برای چاپ معمولی کافی است، ۴ شفاف‌تر و حجیم‌تر.
const double _pixelRatio = 3.0;

// -----------------------------

/// برای سازگاری با صفحه‌های قبلی نگه داشته شده است و دیگر پرتاب نمی‌شود،
/// چون PDF حالا به فایل فونت نیاز ندارد.
class PdfFontMissingException implements Exception {
  const PdfFontMissingException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// ساخت PDF فاکتور (A5) و صورت‌حساب مشتری (A4).
///
/// هر صفحه با موتور رندر فلاتر کشیده می‌شود (همان که فارسی را در برنامه
/// نشان می‌دهد) و به‌صورت تصویر داخل PDF قرار می‌گیرد. نیازی به WebView
/// یا فایل فونت نیست.
class PdfService {
  // ---------------------------------------------------------------
  // فاکتور فروش (A5)
  // ---------------------------------------------------------------

  Future<Uint8List> buildInvoicePdf({
    required Invoice invoice,
    required List<InvoiceItem> items,
    required ShopInfo shop,
  }) async {
    const pageW = 420.0;
    const pageH = 595.0;
    const margin = 22.0;

    final blocks = _invoiceBlocks(invoice, items, shop, pageW - 2 * margin);
    final pages = await _renderPages(
      blocks,
      pageW: pageW,
      pageH: pageH,
      margin: margin,
    );
    return _assemble(pages, PdfPageFormat.a5);
  }

  // ---------------------------------------------------------------
  // صورت‌حساب مشتری (A4)
  // ---------------------------------------------------------------

  Future<Uint8List> buildStatementPdf({
    required CustomerStatement statement,
    required Map<String, List<InvoiceItem>> itemsByInvoice,
    required ShopInfo shop,
    required bool onlyUnsettled,
  }) async {
    const pageW = 595.0;
    const pageH = 842.0;
    const margin = 28.0;

    final blocks = _statementBlocks(
      statement,
      itemsByInvoice,
      shop,
      onlyUnsettled,
      pageW - 2 * margin,
    );
    final pages = await _renderPages(
      blocks,
      pageW: pageW,
      pageH: pageH,
      margin: margin,
    );
    return _assemble(pages, PdfPageFormat.a4);
  }

  // ---------------------------------------------------------------
  // محتوای فاکتور
  // ---------------------------------------------------------------

  static const List<double> _itemFractions = [0.08, 0.38, 0.10, 0.21, 0.23];

  List<_Block> _invoiceBlocks(
    Invoice inv,
    List<InvoiceItem> items,
    ShopInfo shop,
    double w,
  ) {
    final buyer = (inv.customerName ?? '').trim();
    final note = (inv.note ?? '').trim();

    final blocks = <_Block>[
      ..._headerBlocks(shop, 'فاکتور فروش', w),
      _Gap(6),
      _BoxRows(w, [
        ['شماره فاکتور: ${inv.invoiceNo}', 'تاریخ: ${_date(inv.createdAt)}'],
        [
          'خریدار: ${buyer.isEmpty ? '..................' : buyer}',
          'نوع پرداخت: ${inv.isCredit ? 'نسیه' : 'نقدی'}',
        ],
        if (note.isNotEmpty) ['بابت: $note'],
      ]),
      _Gap(8),
      ..._tableBlocks(
        width: w,
        headers: const [
          'ردیف',
          'شرح کالا',
          'تعداد',
          'قیمت واحد (تومان)',
          'جمع (تومان)',
        ],
        rows: _itemRows(items),
        fractions: _itemFractions,
        nameCol: 1,
      ),
      _Gap(8),
      _BoxRows(
        w,
        [
          ['جمع کل', '${_money(inv.total)} تومان'],
        ],
        size: 12,
        bold: true,
      ),
    ];

    if (inv.isCredit) {
      blocks.add(_TextBlock(
        'این فاکتور به‌صورت نسیه و به حساب ${inv.customerName ?? 'مشتری'} ثبت شده است.',
        w,
        size: 9,
      ));
    }

    blocks
      ..add(_Gap(14))
      ..add(_SignBlock(w, 'مهر و امضای فروشنده', 'امضای خریدار'));
    return blocks;
  }

  List<List<String>> _itemRows(List<InvoiceItem> items) {
    return [
      for (var i = 0; i < items.length; i++)
        [
          _digits('${i + 1}'),
          items[i].productName,
          _digits('${items[i].qty}'),
          _money(items[i].unitPrice),
          _money(items[i].total),
        ],
    ];
  }

  // ---------------------------------------------------------------
  // محتوای صورت‌حساب مشتری
  // ---------------------------------------------------------------

  List<_Block> _statementBlocks(
    CustomerStatement st,
    Map<String, List<InvoiceItem>> itemsByInvoice,
    ShopInfo shop,
    bool onlyUnsettled,
    double w,
  ) {
    final c = st.customer;
    final now = DateTime.now().millisecondsSinceEpoch;

    // قدیمی‌ترین اول
    final ascending = st.invoices.reversed.toList();
    final shown = onlyUnsettled
        ? ascending
            .where((i) => (st.paidByInvoice[i.id] ?? 0) < i.total)
            .toList()
        : ascending;

    // جمع برگشتی هر فاکتور
    final returnedByInvoice = <String, int>{};
    for (final r in st.returns) {
      returnedByInvoice[r.invoiceId] =
          (returnedByInvoice[r.invoiceId] ?? 0) + r.total;
    }
    final invoiceNoById = {for (final i in st.invoices) i.id: i.invoiceNo};

    final blocks = <_Block>[
      ..._headerBlocks(
        shop,
        'صورت‌حساب مشتری',
        w,
        nameSize: 18,
        metaSize: 11,
        titleSize: 15,
      ),
      _Gap(6),
      _BoxRows(
        w,
        [
          [
            'مشتری: ${c.name}',
            'تاریخ صدور: ${_date(now, withTime: false)}',
          ],
          if (c.phone.isNotEmpty) ['تلفن: ${_digits(c.phone)}'],
        ],
        size: 11,
      ),
      _Gap(6),
      _BoxRows(
        w,
        [
          [
            'جمع نسیه: ${_money(st.grossCredit)}',
            if (st.returnTotal > 0) 'برگشتی: ${_money(st.returnTotal)}',
            'جمع پرداخت: ${_money(st.paidTotal)}',
            '${st.balance < 0 ? 'بستانکار' : 'مانده'}: ${_money(st.balance.abs())}',
          ],
        ],
        size: 11,
      ),
      _Gap(10),
      _TextBlock(
        onlyUnsettled ? 'اقلام تسویه‌نشده' : 'همه اقلام گرفته‌شده',
        w,
        size: 13,
        bold: true,
      )..keepWithNext = true,
    ];

    if (shown.isEmpty) {
      blocks.add(_TextBlock('فاکتور تسویه‌نشده‌ای وجود ندارد.', w, size: 11));
    }

    for (final inv in shown) {
      final settled = st.paidByInvoice[inv.id] ?? 0;
      final status = settled >= inv.total
          ? 'تسویه شده'
          : (settled > 0
              ? 'مانده: ${_money(inv.total - settled)} تومان'
              : 'تسویه نشده');
      final invNote = (inv.note ?? '').trim();
      final returned = returnedByInvoice[inv.id] ?? 0;

      blocks
        ..add(_BoxRows(
          w,
          [
            [
              'فاکتور ${inv.invoiceNo} - ${_date(inv.createdAt, withTime: false)}${invNote.isEmpty ? '' : ' - برای: $invNote'}',
              status,
            ],
          ],
          size: 11,
          bold: true,
          fill: _subFill,
        )..keepWithNext = true)
        ..addAll(_tableBlocks(
          width: w,
          headers: const [
            'ردیف',
            'شرح کالا',
            'تعداد',
            'قیمت واحد (تومان)',
            'جمع (تومان)',
          ],
          rows: _itemRows(itemsByInvoice[inv.id] ?? const <InvoiceItem>[]),
          fractions: _itemFractions,
          nameCol: 1,
          size: 11,
        ))
        ..add(_TextBlock(
          'جمع فاکتور: ${_money(inv.total)} تومان${returned > 0 ? ' - برگشتی: ${_money(returned)} تومان' : ''}',
          w,
          size: 10,
          align: ui.TextAlign.left,
        ))
        ..add(_Gap(10));
    }

    // برگشتی‌ها و پرداخت‌ها (فقط در حالت «همه اقلام»)
    if (!onlyUnsettled && st.returns.isNotEmpty) {
      blocks
        ..add(_TextBlock('برگشتی‌ها', w, size: 13, bold: true)
          ..keepWithNext = true)
        ..addAll(_tableBlocks(
          width: w,
          headers: const [
            'ردیف',
            'شماره برگشتی',
            'فاکتور',
            'مبلغ (تومان)',
            'تاریخ و علت',
          ],
          rows: [
            for (var i = 0; i < st.returns.length; i++)
              [
                _digits('${i + 1}'),
                st.returns[i].returnNo,
                invoiceNoById[st.returns[i].invoiceId] ?? '',
                _money(st.returns[i].total),
                '${_date(st.returns[i].createdAt, withTime: false)}${(st.returns[i].note ?? '').trim().isEmpty ? '' : ' - ${st.returns[i].note!.trim()}'}',
              ],
          ],
          fractions: const [0.08, 0.22, 0.20, 0.20, 0.30],
          nameCol: 4,
          size: 11,
        ))
        ..add(_Gap(10));
    }

    if (!onlyUnsettled && st.payments.isNotEmpty) {
      blocks
        ..add(_TextBlock('پرداخت‌ها', w, size: 13, bold: true)
          ..keepWithNext = true)
        ..addAll(_tableBlocks(
          width: w,
          headers: const ['ردیف', 'تاریخ', 'مبلغ (تومان)', 'توضیحات'],
          rows: [
            for (var i = 0; i < st.payments.length; i++)
              [
                _digits('${i + 1}'),
                _date(st.payments[i].createdAt),
                _money(st.payments[i].amount),
                st.payments[i].note,
              ],
          ],
          fractions: const [0.08, 0.28, 0.24, 0.40],
          nameCol: 3,
          size: 11,
        ))
        ..add(_Gap(10));
    }

    blocks.add(_BoxRows(
      w,
      [
        [
          st.balance < 0 ? 'بستانکار' : 'مانده بدهی',
          '${_money(st.balance.abs())} تومان',
        ],
      ],
      size: 13,
      bold: true,
    ));

    return blocks;
  }

  // ---------------------------------------------------------------
  // اجزای مشترک
  // ---------------------------------------------------------------

  List<_Block> _headerBlocks(
    ShopInfo shop,
    String title,
    double w, {
    double nameSize = 16,
    double metaSize = 10,
    double titleSize = 14,
  }) {
    return [
      _TextBlock(shop.name, w,
          size: nameSize, bold: true, align: ui.TextAlign.center),
      if (shop.phone.isNotEmpty)
        _TextBlock('تلفن: ${_digits(shop.phone)}', w,
            size: metaSize, align: ui.TextAlign.center),
      if (shop.address.isNotEmpty)
        _TextBlock('آدرس: ${shop.address}', w,
            size: metaSize, align: ui.TextAlign.center),
      _Gap(2),
      _Rule(w),
      _TextBlock(title, w,
          size: titleSize, bold: true, align: ui.TextAlign.center),
    ];
  }

  /// جدول: یک سطر سرستون (که در هر صفحه تکرار می‌شود) و سطرهای داده.
  /// ستون اول سمت راست است.
  List<_Block> _tableBlocks({
    required double width,
    required List<String> headers,
    required List<List<String>> rows,
    required List<double> fractions,
    int nameCol = -1,
    double size = 10,
  }) {
    final head = _TableRowBlock(width, headers, fractions,
        size: size, header: true, nameCol: nameCol);
    final out = <_Block>[head];
    for (final r in rows) {
      final row = _TableRowBlock(width, r, fractions,
          size: size, nameCol: nameCol);
      row.repeatHeader = head;
      out.add(row);
    }
    return out;
  }

  /// چیدن بلوک‌ها در صفحه‌ها و تبدیل هر صفحه به تصویر PNG
  Future<List<Uint8List>> _renderPages(
    List<_Block> blocks, {
    required double pageW,
    required double pageH,
    required double margin,
  }) async {
    final contentH = pageH - 2 * margin;
    final pages = <List<_Block>>[<_Block>[]];
    var y = 0.0;

    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];

      // فاصله‌های اول صفحه لازم نیست
      if (pages.last.isEmpty && b is _Gap) continue;

      // بلوک‌هایی که باید با بعدی‌شان در یک صفحه بمانند
      var need = b.height;
      var j = i;
      while (blocks[j].keepWithNext && j + 1 < blocks.length) {
        j++;
        need += blocks[j].height;
      }

      if (y + need > contentH && pages.last.isNotEmpty) {
        pages.add(<_Block>[]);
        y = 0;
        final h = b.repeatHeader;
        if (h != null) {
          pages.last.add(h);
          y += h.height;
        }
      }
      pages.last.add(b);
      y += b.height;
    }

    final result = <Uint8List>[];
    for (final page in pages) {
      result.add(await _renderPage(page, pageW, pageH, margin));
      // به رابط کاربری فرصت می‌دهیم بین صفحه‌ها نفس بکشد
      await Future<void>.delayed(Duration.zero);
    }
    return result;
  }

  Future<Uint8List> _renderPage(
    List<_Block> blocks,
    double pageW,
    double pageH,
    double margin,
  ) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.scale(_pixelRatio);
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, pageW, pageH),
      ui.Paint()..color = _white,
    );
    canvas.translate(margin, margin);

    var top = 0.0;
    for (final b in blocks) {
      b.paint(canvas, top);
      top += b.height;
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (pageW * _pixelRatio).round(),
      (pageH * _pixelRatio).round(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();

    if (data == null) {
      throw StateError('ساخت تصویر صفحه ناموفق بود');
    }
    return data.buffer.asUint8List();
  }

  /// قرار دادن تصویر هر صفحه در یک صفحه PDF بدون حاشیه
  Future<Uint8List> _assemble(
    List<Uint8List> pngPages,
    PdfPageFormat format,
  ) async {
    final doc = pw.Document();
    final fmt = format.applyMargin(left: 0, top: 0, right: 0, bottom: 0);

    for (final png in pngPages) {
      final image = pw.MemoryImage(png);
      doc.addPage(
        pw.Page(
          pageFormat: fmt,
          margin: pw.EdgeInsets.zero,
          build: (ctx) => pw.Image(
            image,
            width: fmt.width,
            height: fmt.height,
            fit: pw.BoxFit.fill,
          ),
        ),
      );
    }
    return doc.save();
  }

  // ---------------------------------------------------------------
  // ابزارها
  // ---------------------------------------------------------------

  /// تبدیل ارقام به فارسی (اگر فعال باشد)
  String _digits(String s) {
    if (!_persianDigits) return s;
    const en = '0123456789';
    const fa = '۰۱۲۳۴۵۶۷۸۹';
    final sb = StringBuffer();
    for (final ch in s.split('')) {
      final i = en.indexOf(ch);
      sb.write(i >= 0 ? fa[i] : ch);
    }
    return sb.toString();
  }

  String _money(int v) => _digits(formatMoney(v));

  String _date(int ms, {bool withTime = true}) =>
      _digits(formatJalali(ms, withTime: withTime));
}

// -------------------------------------------------------------------
// رنگ‌ها و اندازه‌ها
// -------------------------------------------------------------------

const ui.Color _black = ui.Color(0xFF000000);
const ui.Color _white = ui.Color(0xFFFFFFFF);
const ui.Color _headFill = ui.Color(0xFFE0E0E0);
const ui.Color _subFill = ui.Color(0xFFEEEEEE);

const double _boxPad = 7;
const double _boxVPad = 4;
const double _rowGap = 2;
const double _cellPad = 3;
const double _cellVPad = 4;

ui.Paint _stroke() => ui.Paint()
  ..color = _black
  ..style = ui.PaintingStyle.stroke
  ..strokeWidth = 0.7;

/// آماده‌سازی یک متن راست‌به‌چپ با عرض مشخص
TextPainter _layoutText(
  String text, {
  required double width,
  required double size,
  bool bold = false,
  ui.TextAlign align = ui.TextAlign.right,
}) {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: _black,
        fontSize: size,
        fontWeight: bold ? ui.FontWeight.bold : ui.FontWeight.normal,
        height: 1.45,
      ),
    ),
    textDirection: ui.TextDirection.rtl,
    textAlign: align,
  );
  final w = math.max(width, 1.0);
  tp.layout(minWidth: w, maxWidth: w);
  return tp;
}

// -------------------------------------------------------------------
// بلوک‌های صفحه‌بندی
// -------------------------------------------------------------------

/// هر بلوک ارتفاع مشخصی دارد و به‌صورت یک تکه در یک صفحه قرار می‌گیرد
abstract class _Block {
  /// اگر این بلوک ردیف جدول باشد و صفحه جدید شروع شود، سرستون اول تکرار می‌شود
  _Block? repeatHeader;

  /// این بلوک باید با بلوک بعدی در یک صفحه بماند (مثل عنوان و جدولش)
  bool keepWithNext = false;

  double get height;

  void paint(ui.Canvas canvas, double top);
}

class _Gap extends _Block {
  _Gap(this.h);
  final double h;

  @override
  double get height => h;

  @override
  void paint(ui.Canvas canvas, double top) {}
}

class _Rule extends _Block {
  _Rule(this.width);
  final double width;

  @override
  double get height => 9;

  @override
  void paint(ui.Canvas canvas, double top) {
    canvas.drawLine(
      ui.Offset(0, top + 4),
      ui.Offset(width, top + 4),
      ui.Paint()
        ..color = _black
        ..strokeWidth = 0.9,
    );
  }
}

class _TextBlock extends _Block {
  _TextBlock(
    String text,
    double width, {
    double size = 10,
    bool bold = false,
    ui.TextAlign align = ui.TextAlign.right,
  }) : _tp = _layoutText(text,
            width: width, size: size, bold: bold, align: align);

  final TextPainter _tp;

  @override
  double get height => _tp.height + 2;

  @override
  void paint(ui.Canvas canvas, double top) {
    _tp.paint(canvas, ui.Offset(0, top));
  }
}

class _PlacedText {
  const _PlacedText(this.tp, this.x);
  final TextPainter tp;
  final double x;
}

/// کادری با چند سطر؛ در هر سطر متن‌ها به‌طور مساوی تقسیم می‌شوند.
/// متن اول سمت راست، متن آخر سمت چپ.
class _BoxRows extends _Block {
  _BoxRows(
    this.width,
    List<List<String>> rows, {
    double size = 10,
    bool bold = false,
    this.fill,
  }) {
    for (final row in rows) {
      final n = row.length;
      final cellW = (width - 2 * _boxPad) / n;
      final cells = <_PlacedText>[];
      for (var j = 0; j < n; j++) {
        final align = n == 1
            ? ui.TextAlign.right
            : (j == 0
                ? ui.TextAlign.right
                : (j == n - 1 ? ui.TextAlign.left : ui.TextAlign.center));
        final tp = _layoutText(row[j],
            width: cellW, size: size, bold: bold, align: align);
        cells.add(_PlacedText(tp, _boxPad + (n - 1 - j) * cellW));
      }
      _rows.add(cells);
    }
  }

  final double width;
  final ui.Color? fill;
  final List<List<_PlacedText>> _rows = [];

  double _rowHeight(List<_PlacedText> cells) =>
      cells.map((c) => c.tp.height).reduce(math.max);

  @override
  double get height {
    var h = 2 * _boxVPad;
    for (var i = 0; i < _rows.length; i++) {
      h += _rowHeight(_rows[i]);
      if (i < _rows.length - 1) h += _rowGap;
    }
    return h;
  }

  @override
  void paint(ui.Canvas canvas, double top) {
    final rect = ui.Rect.fromLTWH(0, top, width, height);
    final f = fill;
    if (f != null) {
      canvas.drawRect(rect, ui.Paint()..color = f);
    }
    canvas.drawRect(rect, _stroke());

    var y = top + _boxVPad;
    for (final cells in _rows) {
      for (final c in cells) {
        c.tp.paint(canvas, ui.Offset(c.x, y));
      }
      y += _rowHeight(cells) + _rowGap;
    }
  }
}

/// یک سطر جدول. cells[0] ستون سمت راست است.
class _TableRowBlock extends _Block {
  _TableRowBlock(
    this.width,
    List<String> cells,
    this.fractions, {
    double size = 10,
    bool header = false,
    int nameCol = -1,
  }) : fill = header ? _headFill : null {
    for (var i = 0; i < cells.length; i++) {
      final w = width * fractions[i] - 2 * _cellPad;
      _painters.add(_layoutText(
        cells[i],
        width: w,
        size: size,
        bold: header,
        align: i == nameCol ? ui.TextAlign.right : ui.TextAlign.center,
      ));
    }
    // سرستون باید با اولین سطر داده در یک صفحه بماند
    keepWithNext = header;
  }

  final double width;
  final List<double> fractions;
  final ui.Color? fill;
  final List<TextPainter> _painters = [];

  @override
  double get height {
    final maxH = _painters.map((p) => p.height).reduce(math.max);
    return math.max(18.0, maxH + 2 * _cellVPad);
  }

  @override
  void paint(ui.Canvas canvas, double top) {
    final h = height;
    final f = fill;
    if (f != null) {
      canvas.drawRect(ui.Rect.fromLTWH(0, top, width, h), ui.Paint()..color = f);
    }

    final border = _stroke();
    var x = width;
    for (var i = 0; i < _painters.length; i++) {
      final w = width * fractions[i];
      x -= w;
      final tp = _painters[i];
      tp.paint(canvas, ui.Offset(x + _cellPad, top + (h - tp.height) / 2));
      canvas.drawRect(ui.Rect.fromLTWH(x, top, w, h), border);
    }
  }
}

/// دو کادر خالی برای مهر و امضا. کادر اول سمت راست است.
class _SignBlock extends _Block {
  _SignBlock(this.width, this.rightLabel, this.leftLabel);

  final double width;
  final String rightLabel;
  final String leftLabel;

  static const double _boxH = 72;
  static const double _gap = 12;

  @override
  double get height => _boxH;

  @override
  void paint(ui.Canvas canvas, double top) {
    final boxW = (width - _gap) / 2;
    final border = _stroke();
    final rightX = boxW + _gap;

    canvas.drawRect(ui.Rect.fromLTWH(rightX, top, boxW, _boxH), border);
    canvas.drawRect(ui.Rect.fromLTWH(0, top, boxW, _boxH), border);

    _layoutText(rightLabel, width: boxW - 12, size: 10)
        .paint(canvas, ui.Offset(rightX + 6, top + 6));
    _layoutText(leftLabel, width: boxW - 12, size: 10)
        .paint(canvas, ui.Offset(6, top + 6));
  }
}