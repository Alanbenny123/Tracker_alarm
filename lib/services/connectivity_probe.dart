import 'dart:async';
import 'dart:io';

/// A quick, package-free guess at whether the phone can reach the internet.
///
/// It only looks up a host name, so it can be wrong in both directions: a
/// captive Wi-Fi page still resolves, and a slow network can time out. That is
/// fine for its one job, offering a downloaded map that the person can ignore.
class ConnectivityProbe {
  const ConnectivityProbe({
    this.host = 'www.google.com',
    this.timeout = const Duration(seconds: 3),
  });

  final String host;
  final Duration timeout;

  Future<bool> isOnline() async {
    try {
      final found = await InternetAddress.lookup(host).timeout(timeout);
      return found.isNotEmpty;
    } on SocketException {
      return false;
    } on TimeoutException {
      return false;
    }
  }
}
