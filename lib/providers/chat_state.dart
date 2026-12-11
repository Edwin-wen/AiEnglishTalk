import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/conversation.dart';
import '../models/message.dart';
import '../services/api_client.dart';
import '../services/audio_service.dart';
import '../services/storage_service.dart';
import 'app_state.dart';

class ChatState extends ChangeNotifier {
  final StorageService _storage;
  final ApiClient _api;
  final AudioService _audio;
  final AppState _appState;
  final Uuid _uuid = const Uuid();

  List<Conversation> _conversations = [];
  String? _currentConversationId;
  final Map<String, List<Message>> _messagesByConv = {};

  bool _isSending = false;
  bool _isRecording = false;
  int _recordSeconds = 0;
  Timer? _recordTimer;
  final Set<String> _translatingMessageIds = {};
  String? _playingMessageId;
  StreamSubscription<String?>? _playSub;
  StreamSubscription<String>? _playErrorSub;
  String? _errorMessage;

  ChatState(this._storage, this._api, this._audio, this._appState) {
    _playSub = _audio.playingMessageStream.listen((msgId) {
      _playingMessageId = msgId;
      notifyListeners();
    });
    _playErrorSub = _audio.playbackErrors.listen((message) {
      _errorMessage = '音频播放失败：$message';
      notifyListeners();
    });
  }

  List<Conversation> get conversations {
    final list = List<Conversation>.from(_conversations);
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  Conversation? get currentConversation {
    if (_currentConversationId == null) return null;
    final idx =
        _conversations.indexWhere((c) => c.id == _currentConversationId);
    return idx == -1 ? null : _conversations[idx];
  }

  List<Message> get currentMessages {
    if (_currentConversationId == null) return const [];
    return List.unmodifiable(_messagesByConv[_currentConversationId!] ?? []);
  }

  bool get isSending => _isSending;
  bool get isRecording => _isRecording;
  int get recordSeconds => _recordSeconds;
  String? get playingMessageId => _playingMessageId;
  String? get errorMessage => _errorMessage;

  bool isTranslating(String messageId) =>
      _translatingMessageIds.contains(messageId);

  void clearError() {
    if (_errorMessage != null) {
      _errorMessage = null;
      notifyListeners();
    }
  }

  Future<void> init() async {
    _conversations = _storage.loadConversations();
    if (_conversations.isEmpty) {
      await createNewConversation();
    } else {
      final sorted = conversations;
      await selectConversation(sorted.first.id);
    }
  }

  Future<Conversation> createNewConversation() async {
    final now = DateTime.now();
    final conv = Conversation(
      id: _uuid.v4(),
      title: '新对话',
      createdAt: now,
      updatedAt: now,
    );
    _conversations.insert(0, conv);
    _messagesByConv[conv.id] = [];
    _currentConversationId = conv.id;
    await _storage.saveConversations(_conversations);
    notifyListeners();
    return conv;
  }

  Future<void> selectConversation(String conversationId) async {
    _currentConversationId = conversationId;
    _messagesByConv.putIfAbsent(
      conversationId,
      () => _storage.loadMessages(conversationId),
    );
    notifyListeners();
  }

  Future<void> renameConversation(String conversationId, String newTitle) async {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty) return;
    final idx = _conversations.indexWhere((c) => c.id == conversationId);
    if (idx != -1) {
      _conversations[idx] = _conversations[idx].copyWith(
        title: trimmed,
        updatedAt: DateTime.now(),
      );
      await _storage.saveConversations(_conversations);
      notifyListeners();
    }
  }

  Future<void> deleteConversation(String conversationId) async {
    _conversations.removeWhere((c) => c.id == conversationId);
    _messagesByConv.remove(conversationId);
    await _storage.deleteMessages(conversationId);
    await _storage.saveConversations(_conversations);

    if (_conversations.isEmpty) {
      await createNewConversation();
    } else if (_currentConversationId == conversationId) {
      await selectConversation(conversations.first.id);
    } else {
      notifyListeners();
    }
  }

  Future<void> clearAllConversations() async {
    for (final conv in _conversations) {
      await _storage.deleteMessages(conv.id);
    }
    _conversations.clear();
    _messagesByConv.clear();
    await _storage.saveConversations(_conversations);
    await createNewConversation();
  }

  List<Map<String, String>> _buildHistoryPayload(String convId) {
    final list = _messagesByConv[convId] ?? [];
    final valid = list.where((m) => m.text.trim().isNotEmpty).toList();
    final recent = valid.length > 12 ? valid.sublist(valid.length - 12) : valid;
    return recent
        .map(
          (m) => {
            'role': m.role == MessageRole.user ? 'user' : 'assistant',
            'content': m.text,
          },
        )
        .toList();
  }

  Future<void> _appendMessage(String convId, Message msg) async {
    final list = _messagesByConv.putIfAbsent(convId, () => []);
    list.add(msg);
    await _storage.saveMessages(convId, list);

    final idx = _conversations.indexWhere((c) => c.id == convId);
    if (idx != -1) {
      var title = _conversations[idx].title;
      if (title == '新对话' &&
          msg.role == MessageRole.user &&
          msg.text.trim().isNotEmpty) {
        final raw = msg.text.trim().replaceAll('\n', ' ');
        title = raw.length > 18 ? '${raw.substring(0, 18)}...' : raw;
      }
      _conversations[idx] = _conversations[idx].copyWith(
        title: title,
        updatedAt: DateTime.now(),
      );
      await _storage.saveConversations(_conversations);
    }
  }

  Future<void> sendTextMessage(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || _isSending) return;
    final profile = _appState.activeProfile;
    if (profile == null || (profile.accessToken?.isEmpty ?? true)) {
      await _appState.handleUnauthorized();
      return;
    }

    final convId = _currentConversationId ?? (await createNewConversation()).id;
    final history = _buildHistoryPayload(convId);

    final userMsg = Message(
      id: _uuid.v4(),
      conversationId: convId,
      role: MessageRole.user,
      type: MessageType.text,
      text: text,
      createdAt: DateTime.now(),
    );

    _isSending = true;
    _errorMessage = null;
    await _appendMessage(convId, userMsg);
    notifyListeners();

    try {
      final reply = await _api.chat(
        host: profile.host,
        port: profile.port,
        token: profile.accessToken!,
        message: text,
        history: history,
        systemPrompt: _appState.settings.systemPrompt,
      );
      final aiMsg = Message(
        id: _uuid.v4(),
        conversationId: convId,
        role: MessageRole.assistant,
        type: MessageType.text,
        text: reply,
        createdAt: DateTime.now(),
      );
      await _appendMessage(convId, aiMsg);
    } on UnauthorizedException catch (e) {
      await _appState.handleUnauthorized(e.message);
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _isSending = false;
      notifyListeners();
    }
  }

  Future<bool> startVoiceRecording() async {
    if (_isRecording || _isSending) return false;
    await _audio.stopPlayback();
    final ok = await _audio.startRecording();
    if (!ok) {
      _errorMessage = '需要麦克风权限才能使用语音输入';
      notifyListeners();
      return false;
    }
    _isRecording = true;
    _recordSeconds = 0;
    _errorMessage = null;
    _recordTimer?.cancel();
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _recordSeconds += 1;
      notifyListeners();
    });
    notifyListeners();
    return true;
  }

  Future<void> cancelVoiceRecording() async {
    if (!_isRecording) return;
    _recordTimer?.cancel();
    _isRecording = false;
    _recordSeconds = 0;
    await _audio.stopRecording(cancel: true);
    notifyListeners();
  }

  Future<void> finishAndSendVoiceRecording() async {
    if (!_isRecording) return;
    _recordTimer?.cancel();
    _isRecording = false;
    final rec = await _audio.stopRecording(cancel: false);
    _recordSeconds = 0;

    if (rec.path == null || rec.durationMs < 350) {
      _errorMessage = '录音时间太短，请重试';
      notifyListeners();
      return;
    }

    final profile = _appState.activeProfile;
    if (profile == null || (profile.accessToken?.isEmpty ?? true)) {
      await _appState.handleUnauthorized();
      return;
    }

    final convId = _currentConversationId ?? (await createNewConversation()).id;
    final history = _buildHistoryPayload(convId);

    final userMsgId = _uuid.v4();
    final userMsg = Message(
      id: userMsgId,
      conversationId: convId,
      role: MessageRole.user,
      type: MessageType.voice,
      text: '',
      audioPath: rec.path,
      durationMs: rec.durationMs,
      createdAt: DateTime.now(),
    );

    _isSending = true;
    _errorMessage = null;
    await _appendMessage(convId, userMsg);
    notifyListeners();

    try {
      final res = await _api.voiceChat(
        host: profile.host,
        port: profile.port,
        token: profile.accessToken!,
        audioFilePath: rec.path,
        voice: _appState.settings.ttsVoice,
        speed: _appState.settings.ttsSpeed,
        history: history,
        systemPrompt: _appState.settings.systemPrompt,
      );

      final list = _messagesByConv[convId]!;
      final userIdx = list.indexWhere((m) => m.id == userMsgId);
      if (userIdx != -1) {
        list[userIdx] = list[userIdx].copyWith(text: res.transcript);
        await _storage.saveMessages(convId, list);
      }

      if (res.transcript.isEmpty) {
        _errorMessage = '未识别到有效语音，请靠近麦克风重试';
        return;
      }

      String? aiAudioPath;
      int? aiDurationMs;
      if (res.audioBase64.isNotEmpty) {
        final saved = await _audio.saveBase64Wav(res.audioBase64);
        aiAudioPath = saved.path;
        aiDurationMs = saved.durationMs;
      }

      final aiMsg = Message(
        id: _uuid.v4(),
        conversationId: convId,
        role: MessageRole.assistant,
        type: aiAudioPath != null ? MessageType.voice : MessageType.text,
        text: res.reply,
        audioPath: aiAudioPath,
        durationMs: aiDurationMs,
        createdAt: DateTime.now(),
      );
      await _appendMessage(convId, aiMsg);

      if (_appState.settings.autoPlayReply && aiAudioPath != null) {
        await _audio.togglePlay(aiMsg.id, aiAudioPath);
      }
    } on UnauthorizedException catch (e) {
      await _appState.handleUnauthorized(e.message);
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _isSending = false;
      notifyListeners();
    }
  }

  Future<void> toggleAudioPlayback(Message message) async {
    if (message.audioPath == null || message.audioPath!.isEmpty) {
      _errorMessage = '音频文件不存在';
      notifyListeners();
      return;
    }
    await _audio.togglePlay(message.id, message.audioPath!);
  }

  Future<void> toggleTranscript(Message message) async {
    final convId = message.conversationId;
    final list = _messagesByConv[convId];
    if (list == null) return;

    final idx = list.indexWhere((m) => m.id == message.id);
    if (idx == -1) return;

    list[idx] = message.copyWith(
      isTranscriptExpanded: !message.isTranscriptExpanded,
    );
    await _storage.saveMessages(convId, list);
    notifyListeners();
  }

  Future<void> toggleOrTranslateMessage(Message message) async {
    final targetLang = _appState.settings.translateTargetLang;
    final convId = message.conversationId;
    final list = _messagesByConv[convId];
    if (list == null) return;

    final idx = list.indexWhere((m) => m.id == message.id);
    if (idx == -1) return;

    // If already translated in the same target language, toggle expand/collapse
    if (message.translatedText != null &&
        message.translatedText!.isNotEmpty &&
        message.translatedLang == targetLang) {
      list[idx] = message.copyWith(
        isTranslationExpanded: !message.isTranslationExpanded,
      );
      await _storage.saveMessages(convId, list);
      notifyListeners();
      return;
    }

    if (message.text.trim().isEmpty) {
      _errorMessage = '该语音暂无可翻译的文本内容';
      notifyListeners();
      return;
    }

    final profile = _appState.activeProfile;
    if (profile == null || (profile.accessToken?.isEmpty ?? true)) {
      await _appState.handleUnauthorized();
      return;
    }

    _translatingMessageIds.add(message.id);
    _errorMessage = null;
    notifyListeners();

    try {
      final translated = await _api.translate(
        host: profile.host,
        port: profile.port,
        token: profile.accessToken!,
        text: message.text,
        targetLang: targetLang,
      );
      final currentIdx = list.indexWhere((m) => m.id == message.id);
      if (currentIdx != -1) {
        list[currentIdx] = list[currentIdx].copyWith(
          translatedText: translated,
          translatedLang: targetLang,
          isTranslationExpanded: true,
        );
        await _storage.saveMessages(convId, list);
      }
    } on UnauthorizedException catch (e) {
      await _appState.handleUnauthorized(e.message);
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _translatingMessageIds.remove(message.id);
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _playSub?.cancel();
    _playErrorSub?.cancel();
    super.dispose();
  }
}
