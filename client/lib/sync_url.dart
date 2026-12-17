/// Reads the server address the user typed.
///
/// Plain http:// is allowed only for addresses on the user's own network
/// (10.x, 192.168.x, 172.16 to 172.31, 127.x, 169.254.x, 100.64 to 100.127,
/// localhost, *.local and one-word names). Any other server must use https://,
/// so a password-manager sync is never sent in the clear over the internet by
/// a typing mistake.
class SyncUrlResult {
  /// The cleaned-up address, for example http://192.168.1.20:3000. Null when
  /// there is a [problem].
  final String? url;

  /// A sentence for the user. Null when the address is fine.
  final String? problem;

  const SyncUrlResult.ok(String this.url) : problem = null;
  const SyncUrlResult.bad(String this.problem) : url = null;
}

class SyncUrl {
  const SyncUrl._();

  static final RegExp _address = RegExp(
    r'^(https?)://([A-Za-z0-9.-]+)(?::([0-9]{1,5}))?/?$',
    caseSensitive: false,
  );
  static final RegExp _ipv4 = RegExp(r'^[0-9]+(\.[0-9]+){3}$');

  static bool _privateIpv4(List<int> o) {
    final a = o[0];
    final b = o[1];
    if (a == 10 || a == 127) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 169 && b == 254) return true;
    if (a == 100 && b >= 64 && b <= 127) return true;
    return false;
  }

  static SyncUrlResult normalize(String text) {
    var t = text.trim();
    if (t.isEmpty) {
      return const SyncUrlResult.bad('Type the address of your KeyMaster server.');
    }
    if (!t.contains('://')) t = 'http://$t';

    final match = _address.firstMatch(t);
    if (match == null) {
      return const SyncUrlResult.bad(
        'Use only the address, like http://192.168.1.20:3000',
      );
    }
    final scheme = match.group(1)!.toLowerCase();
    final host = match.group(2)!.toLowerCase();
    final portText = match.group(3);

    int? port;
    if (portText != null) {
      port = int.parse(portText);
      if (port < 1 || port > 65535) {
        return const SyncUrlResult.bad('The port must be a number from 1 to 65535.');
      }
    }

    bool private;
    if (_ipv4.hasMatch(host)) {
      final octets = host.split('.').map(int.parse).toList();
      if (octets.any((o) => o > 255)) {
        return const SyncUrlResult.bad('That is not a valid IP address.');
      }
      private = _privateIpv4(octets);
    } else {
      if (host.startsWith('.') || host.endsWith('.') || host.contains('..')) {
        return const SyncUrlResult.bad('That is not a valid server name.');
      }
      private = host == 'localhost' || host.endsWith('.local') || !host.contains('.');
    }

    if (scheme == 'http' && !private) {
      return const SyncUrlResult.bad(
        'A plain http:// address is only allowed on your own network. '
        'Use https:// for a server on the internet.',
      );
    }

    final port2 = port == null ? '' : ':$port';
    return SyncUrlResult.ok('$scheme://$host$port2');
  }
}
