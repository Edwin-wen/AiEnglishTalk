import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/conversation.dart';
import '../models/message.dart';
import '../models/server_profile.dart';

class AppSettings {
  final bool defaultVoiceMode;
  final String translateTargetLang;
  final bool autoPlayReply;
  final String ttsVoice;
  final double ttsSpeed;
  final String systemPrompt;

  const AppSettings({
    this.defaultVoiceMode = true,
    this.translateTargetLang = 'zh-CN',
    this.autoPlayReply = true,
    this.ttsVoice = 'af_heart',
    this.ttsSpeed = 1.0,
    this.systemPrompt = '',
  });

  AppSettings copyWith({
    bool? defaultVoiceMode,
    String? translateTargetLang,
    bool? autoPlayReply,
    String? ttsVoice,
    double? ttsSpeed,
    String? systemPrompt,
  }) {
    return AppSettings(
      defaultVoiceMode: defaultVoiceMode ?? this.defaultVoiceMode,
      translateTargetLang: translateTargetLang ?? this.translateTargetLang,
      autoPlayReply: autoPlayReply ?? this.autoPlayReply,
      ttsVoice: ttsVoice ?? this.ttsVoice,
      ttsSpeed: ttsSpeed ?? this.ttsSpeed,
      systemPrompt: systemPrompt ?? this.systemPrompt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'defaultVoiceMode': defaultVoiceMode,
      'translateTargetLang': translateTargetLang,
      'autoPlayReply': autoPlayReply,
      'ttsVoice': ttsVoice,
      'ttsSpeed': ttsSpeed,
      'systemPrompt': systemPrompt,
    };
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    return AppSettings(
      defaultVoiceMode: json['defaultVoiceMode'] as bool? ?? true,
      translateTargetLang: json['translateTargetLang'] as String? ?? 'zh-CN',
      autoPlayReply: json['autoPlayReply'] as bool? ?? true,
      ttsVoice: json['ttsVoice'] as String? ?? 'af_heart',
      ttsSpeed: (json['ttsSpeed'] as num?)?.toDouble() ?? 1.0,
      systemPrompt: json['systemPrompt'] as String? ?? '',
    );
  }
}

class StorageService {
  static const _kProfilesKey = 'server_profiles_v1';
  static const _kActiveProfileIdKey = 'active_server_profile_id_v1';
  static const _kConversationsKey = 'conversations_v1';
  static const _kMessagesPrefix = 'messages_v1_';
  static const _kSettingsKey = 'app_settings_v1';

  final SharedPreferences _prefs;

  StorageService(this._prefs);

  static Future<StorageService> create() async {
    final prefs = await SharedPreferences.getInstance();
    return StorageService(prefs);
  }

  List<ServerProfile> loadProfiles() {
    final raw = _prefs.getString(_kProfilesKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(ServerProfile.fromJson)
        .toList();
  }

  Future<void> saveProfiles(List<ServerProfile> profiles) async {
    await _prefs.setString(
      _kProfilesKey,
      jsonEncode(profiles.map((e) => e.toJson()).toList()),
    );
  }

  String? loadActiveProfileId() => _prefs.getString(_kActiveProfileIdKey);

  Future<void> saveActiveProfileId(String? id) async {
    if (id == null) {
      await _prefs.remove(_kActiveProfileIdKey);
    } else {
      await _prefs.setString(_kActiveProfileIdKey, id);
    }
  }

  List<Conversation> loadConversations() {
    final raw = _prefs.getString(_kConversationsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(Conversation.fromJson)
        .toList();
  }

  Future<void> saveConversations(List<Conversation> conversations) async {
    await _prefs.setString(
      _kConversationsKey,
      jsonEncode(conversations.map((e) => e.toJson()).toList()),
    );
  }

  List<Message> loadMessages(String conversationId) {
    final raw = _prefs.getString('$_kMessagesPrefix$conversationId');
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(Message.fromJson)
        .toList();
  }

  Future<void> saveMessages(
    String conversationId,
    List<Message> messages,
  ) async {
    await _prefs.setString(
      '$_kMessagesPrefix$conversationId',
      jsonEncode(messages.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> deleteMessages(String conversationId) async {
    await _prefs.remove('$_kMessagesPrefix$conversationId');
  }

  AppSettings loadSettings() {
    final raw = _prefs.getString(_kSettingsKey);
    if (raw == null || raw.isEmpty) return const AppSettings();
    return AppSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> saveSettings(AppSettings settings) async {
    await _prefs.setString(_kSettingsKey, jsonEncode(settings.toJson()));
  }
}
