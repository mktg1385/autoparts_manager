import '../../core/utils/units.dart';

/// یک فاکتور فروش
class Invoice {
  final String id;
  final String invoiceNo;

  /// نام مشتری. در فاکتور نقدی همان نامی است که تایپ شده، در نسیه نام باطری‌سازی
  final String? customerName;

  /// شناسه مشتری (باطری‌سازی)، فقط در فاکتور نسیه پر است
  final String? customerId;

  /// cash = نقدی، credit = نسیه
  final String paymentType;

  /// برای کدام مشتری یا خودرو (اختیاری)
  final String? note;

  final int total;
  final int createdAt;
  final String deviceId;

  /// زمان ابطال؛ null یعنی فاکتور معتبر است. از جدول invoice_voids می‌آید
  /// (فقط وقتی فاکتور با list/get خوانده شده باشد).
  final int? voidedAt;

  /// دلیل ابطال (اختیاری)
  final String? voidReason;

  const Invoice({
    required this.id,
    required this.invoiceNo,
    this.customerName,
    this.customerId,
    this.paymentType = 'cash',
    this.note,
    required this.total,
    required this.createdAt,
    required this.deviceId,
    this.voidedAt,
    this.voidReason,
  });

  bool get isCredit => paymentType == 'credit';

  /// آیا فاکتور باطل شده است؟
  bool get isVoided => voidedAt != null;

  factory Invoice.fromMap(Map<String, Object?> m) => Invoice(
        id: m['id'] as String,
        invoiceNo: m['invoice_no'] as String,
        customerName: m['customer_name'] as String?,
        customerId: m['customer_id'] as String?,
        paymentType: m['payment_type'] as String,
        note: m['note'] as String?,
        total: m['total'] as int,
        createdAt: m['created_at'] as int,
        deviceId: m['device_id'] as String,
        voidedAt: m['voided_at'] as int?,
        voidReason: m['void_reason'] as String?,
      );

  /// فقط ستون‌های جدول invoices (فیلدهای ابطال ذخیره نمی‌شوند)
  Map<String, Object?> toMap() => {
        'id': id,
        'invoice_no': invoiceNo,
        'customer_name': customerName,
        'customer_id': customerId,
        'payment_type': paymentType,
        'note': note,
        'total': total,
        'created_at': createdAt,
        'device_id': deviceId,
      };
}

/// یک ردیف ثبت‌شده در فاکتور
class InvoiceItem {
  final String id;
  final String invoiceId;
  final String productId;
  final String productName;

  /// مقدار همراه با واحد. '${item.qty}' ← «3» یا «2.5 متر»
  final Quantity qty;

  /// قیمت واحد (برای کالای متری: قیمت هر متر)
  final int unitPrice;

  /// قیمت خرید همان لحظه؛ فقط وقتی فاکتور روی گوشی ادمین ثبت شده پر است
  final int? costPrice;

  const InvoiceItem({
    required this.id,
    required this.invoiceId,
    required this.productId,
    required this.productName,
    required this.qty,
    required this.unitPrice,
    this.costPrice,
  });

  String get unit => qty.unit;

  /// جمع ردیف، گرد‌شده به تومان
  int get total => (qty.value * unitPrice).round();

  factory InvoiceItem.fromMap(Map<String, Object?> m) => InvoiceItem(
        id: m['id'] as String,
        invoiceId: m['invoice_id'] as String,
        productId: m['product_id'] as String,
        productName: m['product_name'] as String,
        qty: Quantity.fromDb(m['qty'], m['unit']),
        unitPrice: m['unit_price'] as int,
        costPrice: m['cost_price'] as int?,
      );
}

/// ردیف پیش‌نویس فاکتور (قبل از ثبت). تعداد و قیمت قابل تغییر است.
class InvoiceDraftLine {
  final String productId;
  final String productName;
  final String? imageName;

  /// piece یا meter
  final String unit;

  /// موجودی کالا در لحظه افزودن، فقط برای هشدار
  final double stock;

  int unitPrice;
  double qty;

  InvoiceDraftLine({
    required this.productId,
    required this.productName,
    this.imageName,
    required this.unit,
    required this.stock,
    required this.unitPrice,
    this.qty = 1,
  });

  /// جمع ردیف، گرد‌شده به تومان
  int get total => (qty * unitPrice).round();
}