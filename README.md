# autoparts_manager
A product management application for spare parts stores# Mahdi Electrical & Auto Parts Manager

A shop-management app for an electrical and auto-parts store, built with Flutter for Android.
It works **without a server and without internet**. Data is stored on each phone, and the phones
sync with each other whenever they are on the **same shop Wi-Fi** (Local-First).

> **Language note:** the app interface is **Persian (Farsi), right-to-left**. Menu and button names
> below are given in English, with the Persian label in parentheses so you can find them in the app.

## Features

- Products with categories, photos, barcodes, and unit-based or per-meter quantities
- Cash and credit sales invoices, with barcode scanning
- Customers (battery shops, etc.) and a credit ledger for each customer
- Sales returns
- Invoice editing and voiding, with a full audit trail
- Print and share invoices as PDF (A5)
- Jalali (Persian) calendar and dates
- Automatic sync between multiple phones over the shop Wi-Fi, even when the app is closed
- Backup and restore in a single `.mbak` file (can be sent through any messenger)
- Two roles: **Admin** and **Seller**

## Requirements

- An Android phone (iOS is not supported yet)
- **All phones must run the same app version**
- For syncing, all phones must be connected to the **same Wi-Fi network**

## Installation (end users)

1. Download the APK from the **Releases** section of this repository.
2. Allow "Install from unknown sources" on your phone.
3. Install the app and open it.
4. Grant the requested permissions: camera (barcode scanning) and notifications (background service).

## Registration and login

### First phone (usually the Admin)

1. Open the app and choose to register.
2. Enter your name, phone number, username, and password. ⚠️
3. Choose the **Admin** role. ⚠️
4. Create a **shop code of 4 to 8 digits**. Every phone in the shop must use this same code. ⚠️
5. If the app shows an "admin code", write it down and keep it somewhere safe. ⚠️
6. Go to **Settings → Shop information** (تنظیمات ← اطلاعات مغازه) and fill in the shop name, phone, and address. They are printed on the invoice header.

### Additional phones (second Admin or Sellers)

1. Install the app on each phone and register.
2. Enter the **same shop code as the first phone**. Phones with a different code will never sync.
3. Choose the correct role. A Seller cannot see purchase prices. ⚠️
4. Connect the phones to the same Wi-Fi and keep the app open so they can find each other.
5. The first sync may take a few minutes. After that, products, customers, and invoices are the same on all phones.

> **Important:** if the first phone already holds real data, set up the other phones **after** it,
> and make a `.mbak` backup from the first phone before doing anything else.

### Login and logout

- Login uses your username and password.
- Changing your password, editing your profile, and logging out are in **Settings → Account**.
- Logging out does **not** delete any data.

## Roles and permissions

| Capability | Admin | Seller |
|---|:--:|:--:|
| Create invoices, customers, returns | ✅ | ✅ |
| Edit invoices | ✅ | ✅ |
| See and change purchase prices | ✅ | ❌ |
| Change sale prices on an invoice | ✅ | ❌ |
| Create and edit products | ✅ | ❌ |
| Void invoices | ✅ | ❌ |
| Change shop information | ✅ | ❌ |
| Backup and restore | ✅ | ❌ |

Purchase prices are never stored on, or synced to, a Seller's phone.

## Daily use

### Creating an invoice
1. In the invoices tab, tap the new-invoice button.
2. Choose **Cash** (نقدی) or **Credit** (نسیه). Credit invoices require choosing a customer.
3. Add products by search or barcode scan, then set the quantity.
4. If the recorded stock is lower than the quantity on the invoice, the app warns you but still lets you save, because the recorded stock may be outdated.
5. Tap **Save invoice** (ثبت فاکتور). Afterwards you can print it or send it as a PDF.

### Editing an invoice
Open the invoice and tap **Edit invoice** (ویرایش فاکتور). The old invoice is voided and a corrected version is saved with the **same date** and a new invoice number. A voided invoice, or one that has returns, cannot be edited.

### Voiding an invoice (Admin only)
Open the invoice and tap **Void invoice** (ابطال فاکتور). The items go back into stock, and the amount is removed from sales totals and from the customer's balance. The invoice stays in the list marked "voided" (باطل شده). This cannot be undone. An invoice that has returns cannot be voided.

### Returns
Open an invoice, tap **Register return** (ثبت برگشتی), then choose the products and quantities.

## Sync

- Each phone has its own database, and changes are exchanged between phones.
- Sync works only over a **shared Wi-Fi network**. A phone hotspot usually does not work and shows the message "not connected to Wi-Fi".
- To sync while the app is closed, turn on **Settings → Background sync** (همگام‌سازی در پس‌زمینه). A persistent notification is shown, and you can set working hours.
- Grant the battery-optimization exemption on the same screen.

### Xiaomi / POCO phones (MIUI)
These phones aggressively kill background services. Do these three things once:
1. Enable **Autostart** for the app.
2. Set **Battery saver** to **No restrictions**.
3. **Lock** the app in the Recents screen.

If you close the app with **Force stop**, the background service stays off until the app is opened again.

## Backup and restore (Admin only)

**Settings → Backup and restore** (تنظیمات ← پشتیبان‌گیری و بازیابی)

- **Create and share:** builds a `.mbak` file that you can send through any messenger or app.
- **Save to phone storage:** saves the file to a folder you choose.
- **Choose file and restore:** replaces the current data with the file's contents.

Notes:
- A backup file contains **purchase prices and the shop code**. Do not share it publicly.
- Restore only works with a file created by the **same database version**.
- Restore only accepts a backup from the **same shop** (same shop code).
- Test restoring on a spare phone first, not on the only phone that holds your real data.
- Make a backup every week and keep a copy somewhere safe.

## Updating the app

1. Make a **`.mbak` backup** on the phone that holds the real data.
2. Install the new version **on every phone**. Installing over the old version keeps the data.
3. **Update all phones at the same time.** Phones with different database versions will not sync.
4. If Android says the signature is different, go back to installing with the original signing key. Uninstalling and reinstalling **erases all data**.

## Troubleshooting

| Problem | Solution |
|---|---|
| Phones do not sync | Both must be on the same Wi-Fi (not a hotspot), use the same shop code, and run the same app version |
| Sync stops when the app is closed | Turn on background sync, grant the battery exemption, and follow the MIUI guide |
| "Event not applied" message | An event arrived before something it depends on. It is retried automatically after a few minutes |
| PDF cannot be created | The font file must exist in `assets/fonts/` (see "Building from source") |
| Lists look stale after a restore | Fully close the app and open it again |

## Known limitations

- Sync traffic is **not encrypted** (it is only signed with HMAC). Use it **only on your own trusted Wi-Fi**.
- A 4 to 8 digit shop code is relatively weak. Do not disclose it.
- If two Admins edit the same invoice at the same time before syncing, two new versions are created. Void one of them.
- If a void and a return for the same invoice are recorded at the same time on two phones, stock or the customer balance may be off. Fix it with a manual stock adjustment.
- Supplier purchases, reports, and dark mode are not built yet.

## Building from source (for developers)

Requirements: Flutter `3.41.5`, Dart `3.11.3`, Android SDK.

```bash
git clone <repository-url>
cd autoparts_manager
flutter pub get
flutter analyze
flutter run
```

Build a release APK:

```bash
flutter build apk --release
```

Output: `build/app/outputs/flutter-apk/app-release.apk`

Notes:
- A Persian font is required for PDF generation and must be placed in `assets/fonts/`. Add the font file yourself and check its **license**.
- Sign every release with **one fixed keystore**, and **never commit it** to the repository.
- `pubspec.yaml` pins `image: 4.8.0` under `dependency_overrides` to resolve a conflict with `archive 4.0.9`. Keep it.

## Tech stack (summary)

- Flutter, Riverpod, sqflite, Material 3
- Sync over plain HTTP using `dart:io` on port `8765`, built on append-only events
- Data model: UUIDs for all records, soft deletes, stock computed as the sum of stock movements
