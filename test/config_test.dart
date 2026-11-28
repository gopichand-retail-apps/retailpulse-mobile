import 'package:flutter_test/flutter_test.dart';
import 'package:retailpulse/app/config.dart';

void main() {
  test('debug builds may use the loopback development service', () {
    expect(parseApiBase('http://127.0.0.1:47320', debug: true), Uri.parse('http://127.0.0.1:47320'));
    expect(parseApiBase('http://localhost:47321', debug: true), Uri.parse('http://localhost:47321'));
  });

  test('cleartext is refused outside debug and for any non-loopback host', () {
    expect(parseApiBase('http://127.0.0.1:47320', debug: false), isNull);
    expect(parseApiBase('http://10.0.2.2:47320', debug: true), isNull);
    expect(parseApiBase('http://192.168.1.20:47320', debug: true), isNull);
  });

  test('accepts only a bare HTTPS origin otherwise', () {
    expect(parseApiBase('https://reports.example.test', debug: false), Uri.parse('https://reports.example.test'));
    expect(parseApiBase('https://reports.example.test/path?x=1', debug: false), isNull);
    expect(parseApiBase('https://user:secret@reports.example.test', debug: false), isNull);
    expect(parseApiBase('', debug: true), isNull);
    expect(parseApiBase('ftp://127.0.0.1', debug: true), isNull);
  });
}
