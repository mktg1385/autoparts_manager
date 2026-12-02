import 'dart:io';

/// آدرس این گوشی در شبکه محلی
class LocalNetwork {
  const LocalNetwork({
    required this.ip,
    required this.interfaceName,
    required this.isWifi,
  });

  final String ip;
  final String interfaceName;

  /// آیا از طریق Wi-Fi وصل است (نه داده موبایل)
  final bool isWifi;
}

/// پیدا کردن آی‌پی این گوشی. اگر به Wi-Fi وصل نباشد، null یا یک شبکه غیر Wi-Fi برمی‌گرداند.
Future<LocalNetwork?> findLocalNetwork() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
    includeLoopback: false,
    includeLinkLocal: false,
  );

  // اولویت با Wi-Fi (در اندروید معمولاً wlan0)
  for (final i in interfaces) {
    if (i.name.toLowerCase().startsWith('wlan') && i.addresses.isNotEmpty) {
      return LocalNetwork(
        ip: i.addresses.first.address,
        interfaceName: i.name,
        isWifi: true,
      );
    }
  }

  // هر شبکه دیگری (مثل هات‌اسپات یا داده موبایل)
  for (final i in interfaces) {
    if (i.addresses.isNotEmpty) {
      return LocalNetwork(
        ip: i.addresses.first.address,
        interfaceName: i.name,
        isWifi: false,
      );
    }
  }
  return null;
}