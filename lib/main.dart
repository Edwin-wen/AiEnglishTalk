import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'pages/home_page.dart';
import 'pages/login_page.dart';
import 'providers/app_state.dart';
import 'providers/chat_state.dart';
import 'services/api_client.dart';
import 'services/audio_service.dart';
import 'services/storage_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final storage = await StorageService.create();
  final apiClient = ApiClient();
  final audioService = AudioService();

  final appState = AppState(storage, apiClient);
  final chatState = ChatState(storage, apiClient, audioService, appState);

  await Future.wait([
    appState.init(),
    chatState.init(),
  ]);

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: appState),
        ChangeNotifierProvider.value(value: chatState),
      ],
      child: const AiEnglishTalkApp(),
    ),
  );
}

class AiEnglishTalkApp extends StatelessWidget {
  const AiEnglishTalkApp({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();

    return MaterialApp(
      title: 'AiEnglishTalk',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2563EB)),
        useMaterial3: true,
      ),
      home: appState.isInitializing
          ? const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            )
          : appState.isAuthenticated
              ? const HomePage()
              : const LoginPage(),
    );
  }
}
