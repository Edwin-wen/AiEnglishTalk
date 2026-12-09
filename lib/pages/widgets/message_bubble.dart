import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/message.dart';
import '../../providers/chat_state.dart';

class MessageBubble extends StatelessWidget {
  final Message message;

  const MessageBubble({super.key, required this.message});

  String _formatDuration(int? durationMs) {
    if (durationMs == null || durationMs <= 0) return '1"';
    final secs = (durationMs / 1000).ceil().clamp(1, 3600);
    return '$secs"';
  }

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == MessageRole.user;
    final theme = Theme.of(context);
    final chatState = context.watch<ChatState>();

    final bubbleColor = isUser
        ? theme.colorScheme.primaryContainer
        : theme.colorScheme.surfaceContainerHighest;
    final textColor = isUser
        ? theme.colorScheme.onPrimaryContainer
        : theme.colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isUser) ...[
            CircleAvatar(
              radius: 16,
              backgroundColor: theme.colorScheme.secondaryContainer,
              child: Icon(
                Icons.smart_toy_outlined,
                size: 18,
                color: theme.colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Column(
              crossAxisAlignment:
                  isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                if (message.type == MessageType.voice)
                  _buildVoiceContent(
                    context,
                    chatState,
                    theme,
                    bubbleColor,
                    textColor,
                    isUser,
                  )
                else
                  _buildTextContent(bubbleColor, textColor),
              ],
            ),
          ),
          if (isUser) ...[
            const SizedBox(width: 8),
            CircleAvatar(
              radius: 16,
              backgroundColor: theme.colorScheme.primary,
              child: Icon(
                Icons.person,
                size: 18,
                color: theme.colorScheme.onPrimary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTextContent(Color bubbleColor, Color textColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bubbleColor,
        borderRadius: BorderRadius.circular(14),
      ),
      child: SelectableText(
        message.text,
        style: TextStyle(color: textColor, fontSize: 15, height: 1.4),
      ),
    );
  }

  Widget _buildActionPill({
    required ThemeData theme,
    required IconData icon,
    required String label,
    VoidCallback? onTap,
    bool isLoading = false,
  }) {
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: isLoading ? null : onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          child: isLoading
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: 14,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildVoiceContent(
    BuildContext context,
    ChatState chatState,
    ThemeData theme,
    Color bubbleColor,
    Color textColor,
    bool isUser,
  ) {
    final isPlaying = chatState.playingMessageId == message.id;
    final isTranslating = chatState.isTranslating(message.id);
    final hasTranscript = message.text.trim().isNotEmpty;
    final hasTranslation =
        message.translatedText != null && message.translatedText!.isNotEmpty;

    final voiceBar = InkWell(
      onTap: () => chatState.toggleAudioPlayback(message),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        constraints: const BoxConstraints(minWidth: 132, maxWidth: 220),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: bubbleColor,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isPlaying ? Icons.stop_circle_outlined : Icons.play_arrow_rounded,
              color: textColor,
              size: 24,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: List.generate(
                  10,
                  (i) => Container(
                    width: 3,
                    height: isPlaying
                        ? (8 + (i % 3) * 6).toDouble()
                        : (6 + (i % 4) * 3).toDouble(),
                    decoration: BoxDecoration(
                      color: textColor.withValues(alpha: isPlaying ? 0.9 : 0.55),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _formatDuration(message.durationMs),
              style: TextStyle(
                color: textColor,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );

    final transcriptButton = _buildActionPill(
      theme: theme,
      icon: message.isTranscriptExpanded
          ? Icons.expand_less_rounded
          : Icons.subject_rounded,
      label: message.isTranscriptExpanded ? '收起原文' : '展示原文',
      onTap: () => chatState.toggleTranscript(message),
    );

    final translateButton = _buildActionPill(
      theme: theme,
      icon: Icons.translate,
      label: hasTranslation && message.isTranslationExpanded ? '收起译文' : '翻译',
      isLoading: isTranslating,
      onTap: () => chatState.toggleOrTranslateMessage(message),
    );

    return Column(
      crossAxisAlignment:
          isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        // 语音条 + 旁边的翻译按钮
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: isUser
              ? [
                  translateButton,
                  const SizedBox(width: 8),
                  Flexible(child: voiceBar),
                ]
              : [
                  Flexible(child: voiceBar),
                  const SizedBox(width: 8),
                  translateButton,
                ],
        ),
        // 语音条下方的展示原文按钮（默认收起，点击后在下方展开原文）
        if (hasTranscript) ...[
          const SizedBox(height: 6),
          transcriptButton,
        ],
        // 语音条下方的英文原文（默认收起，点击展示原文后显示）
        if (hasTranscript && message.isTranscriptExpanded) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.subject_rounded,
                      size: 13,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '原文',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                SelectableText(
                  message.text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurface,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
        // 语音条下方的翻译结果
        if (hasTranslation && message.isTranslationExpanded) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.tertiaryContainer.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: theme.colorScheme.tertiary.withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.translate,
                      size: 13,
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '译文',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onTertiaryContainer,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                SelectableText(
                  message.translatedText!,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: theme.colorScheme.onTertiaryContainer,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
