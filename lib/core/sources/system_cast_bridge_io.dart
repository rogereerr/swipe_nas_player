import 'native/local_media_bridge.dart';

/// Opens system Cast / Wireless Display settings on supported native platforms.
Future<bool> openSystemCastSettings() => LocalMediaBridge.openCastSettings();
