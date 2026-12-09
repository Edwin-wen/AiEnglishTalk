import 'package:ai_english_talk/models/conversation.dart';
import 'package:ai_english_talk/models/message.dart';
import 'package:ai_english_talk/models/server_profile.dart';
import 'package:ai_english_talk/services/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('ApiClient.buildBaseUrl', () {
    test('handles IPv4 and domain', () {
      expect(
        ApiClient.buildBaseUrl('192.168.31.22', 8090),
        'http://192.168.31.22:8090',
      );
      expect(
        ApiClient.buildBaseUrl('http://192.168.31.22:9000/', 8090),
        'http://192.168.31.22:8090',
      );
      expect(
        ApiClient.buildBaseUrl('example.local', 8090),
        'http://example.local:8090',
      );
    });

    test('handles bare and bracketed IPv6', () {
      expect(
        ApiClient.buildBaseUrl('2408:8256:2289:9ab::61e', 8090),
        'http://[2408:8256:2289:9ab::61e]:8090',
      );
      expect(
        ApiClient.buildBaseUrl('[2408:8256:2289:9ab::61e]', 8090),
        'http://[2408:8256:2289:9ab::61e]:8090',
      );
      expect(
        ApiClient.buildBaseUrl('http://[::1]:8090', 8090),
        'http://[::1]:8090',
      );
    });

    test('handles HTTPS tunnel URLs and standard port omission', () {
      expect(
        ApiClient.buildBaseUrl('https://demo-abc.trycloudflare.com', 443),
        'https://demo-abc.trycloudflare.com',
      );
      expect(
        ApiClient.buildBaseUrl('https://ai.example.com/'),
        'https://ai.example.com',
      );
      expect(
        ApiClient.buildBaseUrl('https://ai.example.com', 8443),
        'https://ai.example.com:8443',
      );
      expect(
        ApiClient.buildBaseUrl('http://ai.example.com', 80),
        'http://ai.example.com',
      );
      expect(
        ApiClient.resolvePort('https://ai.example.com', ''),
        443,
      );
      expect(
        ApiClient.validatePort('https://ai.example.com', ''),
        isNull,
      );
      expect(
        ApiClient.validatePort('192.168.31.22', ''),
        isNotNull,
      );
    });

    test('handles non-JSON 502 gateway response without FormatException', () async {
      final client = ApiClient(
        client: MockClient(
          (_) async => http.Response('error code: 502', 502),
        ),
      );
      await expectLater(
        () => client.chat(
          host: 'https://demo.lhr.life',
          port: 443,
          token: 'tok',
          message: 'hello',
        ),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 502)
              .having((e) => e.message, 'message', contains('502')),
        ),
      );
    });
  });

  group('Model serialization', () {
    test('ServerProfile roundtrip', () {
      const profile = ServerProfile(
        id: 'p1',
        name: 'Test',
        host: '2408:8256:2289:9ab::61e',
        port: 8090,
        apiKey: 'secret',
        accessToken: 'tok',
      );
      final restored = ServerProfile.fromJson(profile.toJson());
      expect(restored.id, 'p1');
      expect(restored.displayAddress, '[2408:8256:2289:9ab::61e]:8090');
      expect(restored.accessToken, 'tok');

      const httpsProfile = ServerProfile(
        id: 'p2',
        name: 'Colab',
        host: 'https://demo-abc.trycloudflare.com/',
        port: 443,
        apiKey: 'secret',
      );
      expect(httpsProfile.displayAddress, 'https://demo-abc.trycloudflare.com');
    });

    test('Conversation and Message roundtrip', () {
      final now = DateTime(2026, 12, 9, 23, 0);
      final conv = Conversation(
        id: 'c1',
        title: 'English Practice',
        createdAt: now,
        updatedAt: now,
      );
      final msg = Message(
        id: 'm1',
        conversationId: 'c1',
        role: MessageRole.assistant,
        type: MessageType.voice,
        text: 'Hello there!',
        audioPath: '/tmp/a.wav',
        durationMs: 2400,
        translatedText: '你好！',
        translatedLang: 'zh-CN',
        createdAt: now,
      );
      expect(Conversation.fromJson(conv.toJson()).title, 'English Practice');
      final restoredMsg = Message.fromJson(msg.toJson());
      expect(restoredMsg.role, MessageRole.assistant);
      expect(restoredMsg.type, MessageType.voice);
      expect(restoredMsg.translatedText, '你好！');
      expect(restoredMsg.isTranscriptExpanded, false);

      final expandedMsg = restoredMsg.copyWith(isTranscriptExpanded: true);
      expect(
        Message.fromJson(expandedMsg.toJson()).isTranscriptExpanded,
        true,
      );
    });
  });
}
