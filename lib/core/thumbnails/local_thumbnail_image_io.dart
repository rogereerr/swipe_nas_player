import 'dart:io';

import 'package:flutter/widgets.dart';

/// Renders a local disk-cached thumbnail JPEG without leaking `dart:io` to Web.
Widget buildLocalThumbnailImage(String path, {BoxFit fit = BoxFit.cover}) {
  return Image.file(
    File(path),
    fit: fit,
    cacheWidth: 480,
    errorBuilder: (_, _, _) => const SizedBox.shrink(),
  );
}
