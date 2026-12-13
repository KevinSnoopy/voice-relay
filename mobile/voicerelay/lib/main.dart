import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'state/app_state.dart';
import 'ui/screens.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 手机端的方向契约统一在这里声明（docs/03-ui-mobile.md §2：锁定竖屏）：
  // 屏幕共享全屏页会临时切到横屏，退出后恢复竖屏。
  // 别处只做临时覆盖，不要再各自声明一套。
  try {
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.portraitUp,
    ]);
  } catch (_) {
    // 平台通道不可用时（测试、嵌入式宿主）不影响启动。
  }
  final state = AppState();
  await state.load();
  runApp(VoiceRelayApp(state: state));
}

class VoiceRelayApp extends StatelessWidget {
  const VoiceRelayApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '语音遥控',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(brightness: Brightness.light),
      darkTheme: buildTheme(brightness: Brightness.dark),
      themeMode: ThemeMode.system,
      home: AnimatedBuilder(
        animation: state,
        builder: (context, _) => RootScreen(state: state),
      ),
    );
  }
}
