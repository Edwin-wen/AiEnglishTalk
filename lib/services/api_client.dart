import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  const ApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class UnauthorizedException extends ApiException {
  const UnauthorizedException([super.message = '鉴权失效或密钥错误'])
      : super(statusCode: 401);
}

class LoginResult {
  final String accessToken;
  final int expiresIn;
  final String llmModel;
  final bool stt;
  final bool tts;

  const LoginResult({
    required this.accessToken,
    required this.expiresIn,
    required this.llmModel,
    required this.stt,
    required this.tts,
  });
}

class VoiceChatResult {
  final String transcript;
  final String reply;
  final String audioBase64;
  final int sttMs;
  final int llmMs;
  final int ttsMs;

  const VoiceChatResult({
    required this.transcript,
    required this.reply,
    required this.audioBase64,
    required this.sttMs,
    required this.llmMs,
    required this.ttsMs,
  });
}

class ApiClient {
  final http.Client _client;

  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  static bool isHttpsInput(String rawHost) =>
      rawHost.trim().toLowerCase().startsWith('https://');

  static int resolvePort(String rawHost, String rawPort) {
    final p = int.tryParse(rawPort.trim());
    if (p != null) return p;
    return isHttpsInput(rawHost) ? 443 : 8090;
  }

  static String? validatePort(String rawHost, String? rawPort) {
    final trimmed = (rawPort ?? '').trim();
    if (trimmed.isEmpty) {
      return isHttpsInput(rawHost) ? null : '请输入端口';
    }
    final p = int.tryParse(trimmed);
    if (p == null || p < 1 || p > 65535) {
      return '无效端口';
    }
    return null;
  }

  /// Normalizes IPv4, domain, bare/bracketed IPv6, or HTTPS URL into base URL.
  static String buildBaseUrl(String rawHost, [int? port]) {
    var host = rawHost.trim();
    var scheme = 'http';
    if (host.toLowerCase().startsWith('https://')) {
      scheme = 'https';
      host = host.substring('https://'.length);
    } else if (host.toLowerCase().startsWith('http://')) {
      host = host.substring('http://'.length);
    }

    final slashIndex = host.indexOf('/');
    if (slashIndex >= 0) {
      host = host.substring(0, slashIndex);
    }

    if (host.isEmpty) {
      throw const ApiException('服务端地址不能为空');
    }

    final effectivePort = port ?? (scheme == 'https' ? 443 : 8090);
    final isDefaultPort = (scheme == 'https' && effectivePort == 443) ||
        (scheme == 'http' && effectivePort == 80);

    String formattedHost;
    // Handle already-bracketed IPv6, e.g. `[2408:...]` or `[2408:...]:8090`
    if (host.startsWith('[')) {
      final closeIdx = host.indexOf(']');
      formattedHost = closeIdx > 0 ? host.substring(0, closeIdx + 1) : host;
    } else {
      // Bare IPv6 contains multiple colons
      final firstColon = host.indexOf(':');
      final lastColon = host.lastIndexOf(':');
      if (firstColon != -1 && firstColon != lastColon) {
        formattedHost = '[$host]';
      } else {
        formattedHost = firstColon != -1 ? host.substring(0, firstColon) : host;
      }
    }

    return isDefaultPort
        ? '$scheme://$formattedHost'
        : '$scheme://$formattedHost:$effectivePort';
  }

  Map<String, String> _authHeaders(String? token, {bool jsonBody = true}) {
    final headers = <String, String>{};
    if (jsonBody) {
      headers['Content-Type'] = 'application/json';
    }
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    if (response.statusCode == 401) {
      throw const UnauthorizedException('鉴权失败或登录已过期，请重新验证');
    }

    final rawText = response.bodyBytes.isNotEmpty
        ? utf8.decode(response.bodyBytes, allowMalformed: true).trim()
        : '';

    Map<String, dynamic> body = {};
    var isJson = false;
    if (rawText.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawText);
        if (decoded is Map<String, dynamic>) {
          body = decoded;
          isJson = true;
        }
      } on FormatException {
        isJson = false;
      }
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (isJson && body['detail'] != null) {
        throw ApiException(
          body['detail'].toString(),
          statusCode: response.statusCode,
        );
      }
      if (response.statusCode == 502 ||
          response.statusCode == 503 ||
          response.statusCode == 504) {
        throw ApiException(
          '服务端网关异常 (${response.statusCode})：后端进程可能已退出或响应超时，请查看服务端日志',
          statusCode: response.statusCode,
        );
      }
      final snippet = rawText.length > 120
          ? '${rawText.substring(0, 120)}...'
          : rawText;
      throw ApiException(
        snippet.isNotEmpty
            ? '请求失败 (${response.statusCode})：$snippet'
            : '请求失败 (${response.statusCode})',
        statusCode: response.statusCode,
      );
    }

    if (rawText.isNotEmpty && !isJson) {
      throw ApiException(
        '服务端返回了非 JSON 数据，请检查地址和端口配置',
        statusCode: response.statusCode,
      );
    }
    return body;
  }

  Future<Map<String, dynamic>> health({
    required String host,
    required int port,
  }) async {
    final baseUrl = buildBaseUrl(host, port);
    try {
      final resp = await _client
          .get(Uri.parse('$baseUrl/health'))
          .timeout(const Duration(seconds: 8));
      return _decodeResponse(resp);
    } on TimeoutException {
      throw const ApiException('连接服务端超时，请检查 IP、端口和局域网/IPv6 网络');
    } on SocketException catch (e) {
      throw ApiException('无法连接到服务端：$e');
    }
  }

  Future<LoginResult> login({
    required String host,
    required int port,
    required String apiKey,
  }) async {
    final baseUrl = buildBaseUrl(host, port);
    try {
      final resp = await _client
          .post(
            Uri.parse('$baseUrl/api/auth/login'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'api_key': apiKey}),
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode == 401) {
        throw const UnauthorizedException('访问密钥错误，请核对后重试');
      }
      final data = _decodeResponse(resp);
      final info = (data['server_info'] as Map<String, dynamic>?) ?? {};
      return LoginResult(
        accessToken: data['access_token'] as String? ?? '',
        expiresIn: (data['expires_in'] as num?)?.toInt() ?? 0,
        llmModel: info['llm_model'] as String? ?? 'Qwen4-35B-A3B',
        stt: info['stt'] as bool? ?? false,
        tts: info['tts'] as bool? ?? false,
      );
    } on TimeoutException {
      throw const ApiException('连接服务端超时，请检查 IP、端口与防火墙设置');
    } on SocketException catch (e) {
      throw ApiException('网络不可达：$e');
    }
  }

  Future<Map<String, dynamic>> verify({
    required String host,
    required int port,
    required String token,
  }) async {
    final baseUrl = buildBaseUrl(host, port);
    try {
      final resp = await _client
          .get(
            Uri.parse('$baseUrl/api/auth/verify'),
            headers: _authHeaders(token, jsonBody: false),
          )
          .timeout(const Duration(seconds: 8));
      return _decodeResponse(resp);
    } on TimeoutException {
      throw const ApiException('验证连接超时');
    } on SocketException catch (e) {
      throw ApiException('网络不可达：$e');
    }
  }

  Future<String> chat({
    required String host,
    required int port,
    required String token,
    required String message,
    List<Map<String, String>> history = const [],
    String? systemPrompt,
  }) async {
    final baseUrl = buildBaseUrl(host, port);
    try {
      final payload = <String, dynamic>{
        'message': message,
        'history': history,
        'reasoning_effort': 'off',
      };
      if (systemPrompt != null && systemPrompt.trim().isNotEmpty) {
        payload['system_prompt'] = systemPrompt.trim();
      }
      final resp = await _client
          .post(
            Uri.parse('$baseUrl/api/chat'),
            headers: _authHeaders(token),
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 120));
      final data = _decodeResponse(resp);
      return data['reply'] as String? ?? '';
    } on TimeoutException {
      throw const ApiException('大模型响应超时，请稍后重试');
    } on SocketException catch (e) {
      throw ApiException('网络连接中断：$e');
    }
  }

  Future<VoiceChatResult> voiceChat({
    required String host,
    required int port,
    required String token,
    String? audioFilePath,
    String? text,
    String voice = 'af_heart',
    double speed = 1.0,
    List<Map<String, String>> history = const [],
    String? systemPrompt,
    String language = 'en',
  }) async {
    final baseUrl = buildBaseUrl(host, port);
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('$baseUrl/api/voice_chat'),
    );
    req.headers.addAll(_authHeaders(token, jsonBody: false));
    req.fields['voice'] = voice;
    req.fields['speed'] = speed.toStringAsFixed(2);
    req.fields['history'] = jsonEncode(history);
    req.fields['language'] = language;
    if (text != null && text.trim().isNotEmpty) {
      req.fields['text'] = text.trim();
    }
    if (systemPrompt != null && systemPrompt.trim().isNotEmpty) {
      req.fields['system_prompt'] = systemPrompt.trim();
    }
    if (audioFilePath != null && audioFilePath.isNotEmpty) {
      req.files.add(await http.MultipartFile.fromPath('audio', audioFilePath));
    }

    try {
      final streamed = await _client
          .send(req)
          .timeout(const Duration(seconds: 150));
      final resp = await http.Response.fromStream(streamed);
      final data = _decodeResponse(resp);
      final timings = (data['timings'] as Map<String, dynamic>?) ?? {};
      return VoiceChatResult(
        transcript: data['transcript'] as String? ?? '',
        reply: data['reply'] as String? ?? '',
        audioBase64: data['audio_base64'] as String? ?? '',
        sttMs: (timings['stt_ms'] as num?)?.toInt() ?? 0,
        llmMs: (timings['llm_ms'] as num?)?.toInt() ?? 0,
        ttsMs: (timings['tts_ms'] as num?)?.toInt() ?? 0,
      );
    } on TimeoutException {
      throw const ApiException('语音处理超时，请稍后重试');
    } on SocketException catch (e) {
      throw ApiException('网络连接中断：$e');
    }
  }

  Future<String> translate({
    required String host,
    required int port,
    required String token,
    required String text,
    String targetLang = 'zh-CN',
  }) async {
    final baseUrl = buildBaseUrl(host, port);
    try {
      final resp = await _client
          .post(
            Uri.parse('$baseUrl/api/translate'),
            headers: _authHeaders(token),
            body: jsonEncode({
              'text': text,
              'target_lang': targetLang,
              'source_lang': 'auto',
            }),
          )
          .timeout(const Duration(seconds: 60));
      final data = _decodeResponse(resp);
      return data['translated_text'] as String? ?? '';
    } on TimeoutException {
      throw const ApiException('翻译请求超时');
    } on SocketException catch (e) {
      throw ApiException('网络连接中断：$e');
    }
  }
}
