import 'dart:js_interop';

import 'home_tip.dart';

@JS('nong9HomeTip')
external String? get _nong9HomeTip;

/// Set by web/index.html.
HomeTip? currentHomeTip() => HomeTip.parse(_nong9HomeTip);
