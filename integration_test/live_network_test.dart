// Live-network smoke test, meant to run on a real device.
//
// It talks to `tool/mock_gateway.py`, so it proves the things a host-side unit
// test cannot: that the platform really allows cleartext HTTP to a LAN /
// link-local address, and that the app's own client code works through the
// device's network stack.
//
//   python3 tool/mock_gateway.py --port 8091 --secret devsecret
//   flutter test integration_test/live_network_test.dart -d <device>
//
// The address is injected because Mac<->device addressing differs per setup.
import 'package:ai_english_talk/services/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _host = String.fromEnvironment('MOCK_HOST', defaultValue: '127.0.0.1');
const _port = int.fromEnvironment('MOCK_PORT', defaultValue: 8091);
const _secret = String.fromEnvironment('MOCK_SECRET', defaultValue: 'devsecret');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('health responds over the real network stack', () async {
    final health = await ApiClient().health(host: _host, port: _port);
    expect(health['status'], 'ok');
  });

  test('login, verify, chat, translate and voice_chat round-trip', () async {
    final api = ApiClient();

    final login = await api.login(host: _host, port: _port, apiKey: _secret);
    expect(login.accessToken, isNotEmpty);
    expect(login.tts, isTrue);

    await api.verify(host: _host, port: _port, token: login.accessToken);

    final reply = await api.chat(
      host: _host,
      port: _port,
      token: login.accessToken,
      message: 'hello from an integration test',
    );
    expect(reply, contains('hello from an integration test'));

    final translated = await api.translate(
      host: _host,
      port: _port,
      token: login.accessToken,
      text: 'good morning',
    );
    expect(translated, isNotEmpty);

    // Exercises multipart upload + a base64 audio payload coming back.
    final voice = await api.voiceChat(
      host: _host,
      port: _port,
      token: login.accessToken,
      text: 'hello there',
    );
    expect(voice.transcript, isNotEmpty);
    expect(voice.reply, isNotEmpty);
    expect(voice.audioBase64, isNotEmpty);
  });

  test('a wrong secret is rejected with 401', () async {
    await expectLater(
      () => ApiClient().login(host: _host, port: _port, apiKey: 'wrong'),
      throwsA(isA<UnauthorizedException>()),
    );
  });
}
