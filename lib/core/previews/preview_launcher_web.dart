/// Web stub for [PreviewLaunchResult] / [PreviewLauncher].
///
/// No filesystem or detached process on web; always reports unsupported.
class PreviewLaunchResult {
  const PreviewLaunchResult({
    required this.launched,
    required this.message,
  });

  final bool launched;
  final String message;
}

class PreviewLauncher {
  const PreviewLauncher();

  Future<PreviewLaunchResult> startAll(List<String> roots) async {
    return const PreviewLaunchResult(
      launched: false,
      message: '后台预览仅支持 Windows 桌面端',
    );
  }
}
