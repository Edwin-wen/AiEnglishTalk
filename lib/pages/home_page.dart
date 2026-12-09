import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/chat_state.dart';
import 'widgets/app_drawer.dart';
import 'widgets/chat_input_bar.dart';
import 'widgets/message_bubble.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _scrollCtrl = ScrollController();
  int _lastMsgCount = 0;

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final chatState = context.watch<ChatState>();
    final messages = chatState.currentMessages;
    final title = chatState.currentConversation?.title ?? '新对话';

    if (messages.length != _lastMsgCount) {
      _lastMsgCount = messages.length;
      _scrollToBottom();
    }

    if (chatState.errorMessage != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final msg = chatState.errorMessage;
        if (msg != null && mounted) {
          chatState.clearError();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg)),
          );
        }
      });
    }

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: '新建对话',
            icon: const Icon(Icons.add_comment_outlined),
            onPressed: () => chatState.createNewConversation(),
          ),
        ],
      ),
      drawer: const AppDrawer(),
      body: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.record_voice_over_outlined,
                            size: 56,
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.65),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            '点击或长按下方按钮开始语音对话',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '也可点击左下角键盘图标切换文字输入模式',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      return MessageBubble(message: messages[index]);
                    },
                  ),
          ),
          const ChatInputBar(),
        ],
      ),
    );
  }
}
