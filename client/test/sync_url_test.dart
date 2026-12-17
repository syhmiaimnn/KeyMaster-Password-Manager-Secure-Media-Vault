// Generated from hand-written tables (mirror/sync_cases.py).
import 'package:client/sync_url.dart';
import 'package:flutter_test/flutter_test.dart';

class _Case {
  final String name;
  final String typed;
  final String? url;
  final String? problem;

  const _Case(this.name, this.typed, this.url, this.problem);
}

const List<_Case> _cases = [
  _Case('plain LAN address with port', '192.168.1.20:3000', 'http://192.168.1.20:3000', null),
  _Case('scheme given', 'http://192.168.1.20:3000', 'http://192.168.1.20:3000', null),
  _Case('trailing slash and spaces', '  http://192.168.0.5:3000/  ', 'http://192.168.0.5:3000', null),
  _Case('upper case is lowered', 'HTTP://MyPC.LOCAL:3000', 'http://mypc.local:3000', null),
  _Case('localhost', 'localhost:3000', 'http://localhost:3000', null),
  _Case('emulator host', '10.0.2.2:3000', 'http://10.0.2.2:3000', null),
  _Case('172.16 private', '172.16.0.9:3000', 'http://172.16.0.9:3000', null),
  _Case('172.31 private', '172.31.255.1', 'http://172.31.255.1', null),
  _Case('172.32 is public', '172.32.0.1', null, 'A plain http:// address is only allowed on your own network. Use https:// for a server on the internet.'),
  _Case('172.15 is public', '172.15.0.1', null, 'A plain http:// address is only allowed on your own network. Use https:// for a server on the internet.'),
  _Case('192.169 is public', '192.169.1.1', null, 'A plain http:// address is only allowed on your own network. Use https:// for a server on the internet.'),
  _Case('10 range', '10.20.30.40:8080', 'http://10.20.30.40:8080', null),
  _Case('loopback range', '127.0.0.1:3000', 'http://127.0.0.1:3000', null),
  _Case('link local', '169.254.1.1', 'http://169.254.1.1', null),
  _Case('shared address space (Tailscale style)', '100.64.0.1:3000', 'http://100.64.0.1:3000', null),
  _Case('100.63 is public', '100.63.0.1', null, 'A plain http:// address is only allowed on your own network. Use https:// for a server on the internet.'),
  _Case('single word host', 'mypc:3000', 'http://mypc:3000', null),
  _Case('public name over http is refused', 'example.com', null, 'A plain http:// address is only allowed on your own network. Use https:// for a server on the internet.'),
  _Case('public name over https is fine', 'https://example.com', 'https://example.com', null),
  _Case('https with port', 'https://sync.example.com:8443/', 'https://sync.example.com:8443', null),
  _Case('https on a private address is fine', 'https://192.168.1.20:3000', 'https://192.168.1.20:3000', null),
  _Case('empty', '   ', null, 'Type the address of your KeyMaster server.'),
  _Case('path is refused', 'http://192.168.1.20:3000/api', null, 'Use only the address, like http://192.168.1.20:3000'),
  _Case('other scheme is refused', 'ftp://192.168.1.20', null, 'Use only the address, like http://192.168.1.20:3000'),
  _Case('spaces inside are refused', 'http://192.168.1.20 :3000', null, 'Use only the address, like http://192.168.1.20:3000'),
  _Case('user info is refused', 'http://me@192.168.1.20:3000', null, 'Use only the address, like http://192.168.1.20:3000'),
  _Case('port zero', '192.168.1.20:0', null, 'The port must be a number from 1 to 65535.'),
  _Case('port too big', '192.168.1.20:65536', null, 'The port must be a number from 1 to 65535.'),
  _Case('port 65535 is fine', '192.168.1.20:65535', 'http://192.168.1.20:65535', null),
  _Case('octet over 255', '192.168.1.300:3000', null, 'That is not a valid IP address.'),
  _Case('dots in a row', 'my..pc.local', null, 'That is not a valid server name.'),
  _Case('leading dot', '.local', null, 'That is not a valid server name.'),
];

void main() {
  group('SyncUrl table', () {
    for (final c in _cases) {
      test(c.name, () {
        final result = SyncUrl.normalize(c.typed);
        expect(result.url, c.url);
        expect(result.problem, c.problem);
      });
    }
  });
}
