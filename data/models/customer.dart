import 'invoice.dart';
import 'sale_return.dart';

/// مشتری ثابت (مثلاً یک باطری‌سازی)
class Customer {
  final String id;
  final String name;
  final String phone;
  final String note;
  final int updatedAt;
  final String updatedBy;
  final bool isDeleted;

  const Customer({
    required this.id,
    required this.name,
    this.phone = '',
    this.note = '',
    required this.updatedAt,
    required this.updatedBy,
    this.isDeleted = false,
  });

  factory Customer.fromMap(Map<String, Object?> m) => Customer(
        id: m['id'] as String,
        name: m['name'] as String,
        phone: m['phone'] as String,
        note: m['note'] as String,
        updatedAt: m['updated_at'] as int,
        updatedBy: m['updated_by'] as String,
        isDeleted: (m['is_deleted'] as int) == 1,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'phone': phone,
        'note': note,
        'updated_at': updatedAt,
        'updated_by': updatedBy,
        'is_deleted': isDeleted ? 1 : 0,
      };
}

/// مشتری همراه با مانده حساب
class CustomerWithBalance {
  final Customer customer;

  /// جمع فاکتورهای نسیه پس از کسر برگشتی‌ها
  final int creditTotal;

  /// جمع پرداخت‌ها
  final int paidTotal;

  const CustomerWithBalance({
    required this.customer,
    required this.creditTotal,
    required this.paidTotal,
  });

  /// مثبت = بدهکار، منفی = بستانکار
  int get balance => creditTotal - paidTotal;
}

/// یک پرداخت از طرف مشتری
class Payment {
  final String id;
  final String customerId;
  final int amount;
  final String note;
  final int createdAt;
  final String deviceId;

  const Payment({
    required this.id,
    required this.customerId,
    required this.amount,
    this.note = '',
    required this.createdAt,
    required this.deviceId,
  });

  factory Payment.fromMap(Map<String, Object?> m) => Payment(
        id: m['id'] as String,
        customerId: m['customer_id'] as String,
        amount: m['amount'] as int,
        note: m['note'] as String,
        createdAt: m['created_at'] as int,
        deviceId: m['device_id'] as String,
      );
}

/// صورت‌حساب کامل یک مشتری
class CustomerStatement {
  final Customer customer;

  /// فاکتورهای نسیه، جدیدترین اول
  final List<Invoice> invoices;

  /// پرداخت‌ها، جدیدترین اول
  final List<Payment> payments;

  /// برگشتی‌های فاکتورهای نسیه این مشتری، جدیدترین اول
  final List<SaleReturn> returns;

  /// مقدار تسویه‌شده هر فاکتور: برگشتی‌های همان فاکتور + سهم پرداخت‌ها
  /// (پرداخت‌ها از قدیمی‌ترین فاکتور شروع به تسویه می‌کنند)
  final Map<String, int> paidByInvoice;

  /// جمع فاکتورهای نسیه، پیش از کسر برگشتی
  final int grossCredit;

  /// جمع برگشتی‌ها
  final int returnTotal;

  /// جمع پرداخت‌ها
  final int paidTotal;

  const CustomerStatement({
    required this.customer,
    required this.invoices,
    required this.payments,
    required this.returns,
    required this.paidByInvoice,
    required this.grossCredit,
    required this.returnTotal,
    required this.paidTotal,
  });

  /// جمع نسیه پس از کسر برگشتی‌ها
  int get creditTotal => grossCredit - returnTotal;

  /// مانده حساب: مثبت = بدهکار، منفی = بستانکار
  int get balance => creditTotal - paidTotal;
}