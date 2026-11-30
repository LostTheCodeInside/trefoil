import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'profile/wireguard_config.dart';

/// Something another app handed over: text shared to Trefoil, or a link tapped in a
/// browser or a chat.
///
/// Never imported as it arrives. Any app can send it, and any page can open a link,
/// so it only fills in the add sheet and the user decides from there.
sealed class IncomingImport {
  const IncomingImport();

  /// Longer than any list of links someone would share. Anything past it is not what
  /// this is for, and is dropped rather than parsed.
  static const maxLength = 256 * 1024;

  /// Says what [raw] is, or null when there is nothing in it to offer.
  static IncomingImport? classify(String raw) {
    final text = raw.trim();
    if (text.isEmpty || text.length > maxLength) return null;

    if (!text.contains(_whitespace)) {
      final uri = Uri.tryParse(text);
      switch ((uri?.scheme.toLowerCase(), uri?.host.toLowerCase())) {
        // The links subscription panels put behind their "Import to sing-box" and
        // "Import to Clash" buttons. The subscription is in the url parameter.
        case ('sing-box', 'import-remote-profile'):
          return _subscription(uri!.queryParameters['url'], _decoded(uri.fragment));
        case ('clash' || 'clashmeta', 'install-config'):
          return _subscription(uri!.queryParameters['url'], uri.queryParameters['name']);
        // An address on its own is most likely a subscription. If it is not, fetching
        // it says so, and only once the user asked.
        case ('http' || 'https', _):
          return _subscription(text, null);
      }
    }

    if (WireGuardConfig.looksLikeConf(text)) return IncomingLinks(text);

    // A chat message often says something around its links ("Your config:"). Keep
    // each link from where it starts to the end of its line, since a name after the
    // # may have spaces in it.
    final links = [
      for (final line in const LineSplitter().convert(text))
        if (_linkStart.firstMatch(line) case final match?) line.substring(match.start).trim(),
    ];
    // Nothing recognisable still opens the sheet, with the text as it came, so the
    // user sees what arrived and why it cannot be added.
    return IncomingLinks(links.isEmpty ? text : links.join('\n'));
  }

  static final _whitespace = RegExp(r'\s');

  /// The schemes ShareLink.parse reads, not preceded by a letter (so "https://" is
  /// not an "ss://" link).
  static final _linkStart = RegExp(
    r'(?<![A-Za-z0-9+.-])'
    r'(?:vless|vmess|trojan|ss|hysteria2|hy2|hysteria|hy|tuic|anytls|socks5?|wireguard|wg|vpn)://',
    caseSensitive: false,
  );

  static IncomingSubscription? _subscription(String? url, String? name) {
    final address = Uri.tryParse(url?.trim() ?? '');
    if (address == null ||
        !(address.isScheme('http') || address.isScheme('https')) ||
        address.host.isEmpty) {
      return null;
    }
    final label = (name ?? '').trim();
    return IncomingSubscription(
      url: address.toString(),
      name: label.length > 100 ? label.substring(0, 100) : label,
    );
  }

  static String _decoded(String component) {
    try {
      return Uri.decodeComponent(component);
    } on ArgumentError {
      return component;
    }
  }
}

/// One or more share links, or a WireGuard `.conf`: what the share-link tab takes.
final class IncomingLinks extends IncomingImport {
  const IncomingLinks(this.text);

  final String text;

  @override
  bool operator ==(Object other) => other is IncomingLinks && other.text == text;

  @override
  int get hashCode => text.hashCode;

  @override
  String toString() => 'IncomingLinks($text)';
}

/// A subscription address, with the name the link gave it if any.
final class IncomingSubscription extends IncomingImport {
  const IncomingSubscription({required this.url, this.name = ''});

  final String url;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is IncomingSubscription && other.url == url && other.name == name;

  @override
  int get hashCode => Object.hash(url, name);

  @override
  String toString() => 'IncomingSubscription($url, $name)';
}

/// Takes what the platform side holds for the app.
///
/// The first one comes with the intent that started the app, before anything here
/// listens, so the platform side keeps it until it is taken; later ones are announced
/// with "arrived" and taken the same way.
class IncomingImports {
  IncomingImports({@visibleForTesting MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('trefoil/incoming');

  static final instance = IncomingImports();

  final MethodChannel _channel;
  void Function(IncomingImport)? _listener;

  /// Hands [listener] each import from now on, and the one waiting, if any.
  ///
  /// One listener at a time: a newer one replaces the last, so a rebuilt shell takes
  /// over from the one it replaces.
  void listen(void Function(IncomingImport) listener) {
    _listener = listener;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'arrived') await _take();
    });
    unawaited(_take());
  }

  /// Stops handing imports to [listener], if it is still the one listening.
  void stopListening(void Function(IncomingImport) listener) {
    // Equal rather than identical: two tear-offs of one method are equal, not the same.
    if (_listener != listener) return;
    _listener = null;
    _channel.setMethodCallHandler(null);
  }

  Future<void> _take() async {
    final String? text;
    try {
      text = await _channel.invokeMethod<String>('take');
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
    if (text == null) return;
    final item = IncomingImport.classify(text);
    if (item != null) _listener?.call(item);
  }
}
