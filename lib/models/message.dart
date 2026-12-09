enum MessageRole { user, assistant }

enum MessageType { text, voice }

class Message {
  final String id;
  final String conversationId;
  final MessageRole role;
  final MessageType type;
  final String text;
  final String? audioPath;
  final int? durationMs;
  final String? translatedText;
  final String? translatedLang;
  final bool isTranscriptExpanded;
  final bool isTranslationExpanded;
  final DateTime createdAt;

  const Message({
    required this.id,
    required this.conversationId,
    required this.role,
    required this.type,
    required this.text,
    this.audioPath,
    this.durationMs,
    this.translatedText,
    this.translatedLang,
    this.isTranscriptExpanded = false,
    this.isTranslationExpanded = true,
    required this.createdAt,
  });

  Message copyWith({
    String? id,
    String? conversationId,
    MessageRole? role,
    MessageType? type,
    String? text,
    String? audioPath,
    int? durationMs,
    String? translatedText,
    String? translatedLang,
    bool? isTranscriptExpanded,
    bool? isTranslationExpanded,
    DateTime? createdAt,
  }) {
    return Message(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      role: role ?? this.role,
      type: type ?? this.type,
      text: text ?? this.text,
      audioPath: audioPath ?? this.audioPath,
      durationMs: durationMs ?? this.durationMs,
      translatedText: translatedText ?? this.translatedText,
      translatedLang: translatedLang ?? this.translatedLang,
      isTranscriptExpanded: isTranscriptExpanded ?? this.isTranscriptExpanded,
      isTranslationExpanded:
          isTranslationExpanded ?? this.isTranslationExpanded,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'conversationId': conversationId,
      'role': role.name,
      'type': type.name,
      'text': text,
      'audioPath': audioPath,
      'durationMs': durationMs,
      'translatedText': translatedText,
      'translatedLang': translatedLang,
      'isTranscriptExpanded': isTranscriptExpanded,
      'isTranslationExpanded': isTranslationExpanded,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory Message.fromJson(Map<String, dynamic> json) {
    final roleName = json['role'] as String? ?? 'user';
    final typeName = json['type'] as String? ?? 'text';
    return Message(
      id: json['id'] as String? ?? '',
      conversationId: json['conversationId'] as String? ?? '',
      role: roleName == 'assistant'
          ? MessageRole.assistant
          : MessageRole.user,
      type: typeName == 'voice' ? MessageType.voice : MessageType.text,
      text: json['text'] as String? ?? '',
      audioPath: json['audioPath'] as String?,
      durationMs: (json['durationMs'] as num?)?.toInt(),
      translatedText: json['translatedText'] as String?,
      translatedLang: json['translatedLang'] as String?,
      isTranscriptExpanded: json['isTranscriptExpanded'] as bool? ?? false,
      isTranslationExpanded: json['isTranslationExpanded'] as bool? ?? true,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}
