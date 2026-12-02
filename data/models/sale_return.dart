import '../../core/utils/units.dart';
import 'invoice.dart';

/// یک فاکتور برگشتی (مرجوعی)
class SaleReturn {
  final String id;
  final String returnNo;
  final String invoiceId;

  /// فقط برای برگشتیِ فاکتور نسیه پر است
  final String? customerId;

  final int total;

  /// علت برگشت (اختیاری)
  final String? note;

  final int createdAt;
  final String deviceId;

  const SaleReturn({
    required this.id,
    required this.returnNo,
    required this.invoiceId,
    this.customerId,
    required this.total,
    this.note,
    required this.createdAt,
    required this.deviceId,
  });

  factory SaleReturn.fromMap(Map<String, Object?> m) => SaleReturn(
        id: m['id'] as String,
        returnNo: m['return_no'] as String,
        invoiceId: m['invoice_id'] as String,
        customerId: m['customer_id'] as String?,
        total: m['total'] as int,
        note: m['note'] as String?,
        createdAt: m['created_at'] as int,
        deviceId: m['device_id'] as String,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'return_no': returnNo,
        'invoice_id': invoiceId,
        'customer_id': customerId,
        'total': total,
        'note': note,
        'created_at': createdAt,
        'device_id': deviceId,
      };
}

/// یک ردیف ثبت‌شده در فاکتور برگشتی
class ReturnItem {
  final String id;
  final String returnId;
  final String invoiceItemId;
  final String productId;
  final String productName;

  /// مقدار همراه با واحد. '${item.qty}' ← «3» یا «2.5 متر»
  final Quantity qty;

  final int unitPrice;

  const ReturnItem({
    required this.id,
    required this.returnId,
    required this.invoiceItemId,
    required this.productId,
    required this.productName,
    required this.qty,
    required this.unitPrice,
  });

  /// جمع ردیف، گرد‌شده به تومان
  int get total => (qty.value * unitPrice).round();

  factory ReturnItem.fromMap(Map<String, Object?> m) => ReturnItem(
        id: m['id'] as String,
        returnId: m['return_id'] as String,
        invoiceItemId: m['invoice_item_id'] as String,
        productId: m['product_id'] as String,
        productName: m['product_name'] as String,
        qty: Quantity.fromDb(m['qty'], m['unit']),
        unitPrice: m['unit_price'] as int,
      );
}

/// یک ردیف فاکتور همراه با مقدار قبلاً برگشت‌شده (برای صفحه ثبت برگشتی)
class ReturnableLine {
  final InvoiceItem item;
  final double returnedQty;

  const ReturnableLine({required this.item, required this.returnedQty});

  /// مقدار قابل برگشت = فروخته‌شده − قبلاً برگشت‌شده
  double get available => roundQty(item.qty.value - returnedQty);
}