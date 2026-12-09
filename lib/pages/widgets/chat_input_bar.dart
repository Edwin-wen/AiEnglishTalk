import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../providers/chat_state.dart';

class ChatInputBar extends StatefulWidget {
  const ChatInputBar({super.key});

  @override
  State<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<ChatInputBar> {
  final _textCtrl = TextEditingController();
  late bool _voiceMode;

  @override
  void initState() {
    super.initState();
    _voiceMode = context.read<AppState>().settings.defaultVoiceMode;
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendText(ChatState chatState) async {
    final text = _textCtrl.text;
    if (text.trim().isEmpty) return;
    _textCtrl.clear();
    await chatState.sendTextMessage(text);
  }

  @override
  Widget build(BuildContext context) {
    final chatState = context.watch<ChatState>();
    final theme = Theme.of(context);
    final isBusy = chatState.isSending;
    final isRecording = chatState.isRecording;

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        10,
        8,
        10,
        8 + MediaQuery.of(context).padding.bottom,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            tooltip: _voiceMode ? '切换为文字输入' : '切换为语音输入',
            onPressed: isRecording || isBusy
                ? null
                : () => setState(() => _voiceMode = !_voiceMode),
            icon: Icon(
              _voiceMode ? Icons.keyboard_alt_outlined : Icons.mic_none_rounded,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _voiceMode
                ? _buildVoiceButton(context, chatState, theme, isBusy, isRecording)
                : _buildTextField(context, chatState, theme, isBusy),
          ),
          if (_voiceMode && isRecording) ...[
            const SizedBox(width: 6),
            IconButton(
              tooltip: '取消录音',
              onPressed: () => chatState.cancelVoiceRecording(),
              icon: Icon(
                Icons.close_rounded,
                color: theme.colorScheme.error,
              ),
            ),
          ],
          if (!_voiceMode) ...[
            const SizedBox(width: 6),
            FilledButton(
              onPressed: isBusy ? null : () => _sendText(chatState),
              style: FilledButton.styleFrom(
                shape: const CircleBorder(),
                padding: const EdgeInsets.all(12),
              ),
              child: isBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded, size: 20),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildVoiceButton(
    BuildContext context,
    ChatState chatState,
    ThemeData theme,
    bool isBusy,
    bool isRecording,
  ) {
    return GestureDetector(
      onLongPressStart: isBusy ? null : (_) => chatState.startVoiceRecording(),
      onLongPressEnd: isBusy
          ? null
          : (_) => chatState.finishAndSendVoiceRecording(),
      child: FilledButton.icon(
        onPressed: isBusy
            ? null
            : () {
                if (isRecording) {
                  chatState.finishAndSendVoiceRecording();
                } else {
                  chatState.startVoiceRecording();
                }
              },
        style: FilledButton.styleFrom(
          backgroundColor: isRecording
              ? theme.colorScheme.error
              : theme.colorScheme.primaryContainer,
          foregroundColor: isRecording
              ? theme.colorScheme.onError
              : theme.colorScheme.onPrimaryContainer,
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
        ),
        icon: isBusy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(isRecording ? Icons.stop_rounded : Icons.mic_rounded),
        label: Text(
          isBusy
              ? '大模型思考与合成中...'
              : isRecording
                  ? '正在录音 ${chatState.recordSeconds}s（点击发送）'
                  : '点击或长按说话',
        ),
      ),
    );
  }

  Widget _buildTextField(
    BuildContext context,
    ChatState chatState,
    ThemeData theme,
    bool isBusy,
  ) {
    return TextField(
      controller: _textCtrl,
      enabled: !isBusy,
      minLines: 1,
      maxLines: 4,
      textInputAction: TextInputAction.send,
      onSubmitted: (_) => _sendText(chatState),
      decoration: InputDecoration(
        hintText: '输入消息与本地大模型对话...',
        filled: true,
        fillColor: theme.colorScheme.surfaceContainerLow,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(22),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}
