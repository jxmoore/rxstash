import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/app.dart';
import 'package:rxstash/features/inbox/import_coordinator.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final container = ProviderContainer();
  // Shared files and the watched folder feed the Inbox (#57, #58).
  unawaited(container.read(importCoordinatorProvider).start());
  runApp(
    UncontrolledProviderScope(container: container, child: const RxStashApp()),
  );
}
