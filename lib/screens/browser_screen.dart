// The in-app browser's screen: a tab strip, a toolbar, and ONE native web view.
//
// Opened from the home "+" sheet's Browser row (`BrowserScreen.route`). Its
// job is narrow: get a link on screen so a media link can be handed to the
// player or saved to the device. No bookmarks, no history list, no incognito,
// no favicon fetching - every one of those is a decision the approved design
// did not make, and each would need its own storage story.
//
// The one rule that shapes this whole file: ONLY THE SELECTED TAB MOUNTS ITS
// WEB VIEW (`lib/models/browser_tab.dart` says why - N live WebViews next to a
// 4K decoder on a 192 MB heap). So the screen owns the controller per tab
// (the viewId-to-controller map), mounts a single `BrowserView` for the active
// tab, and rebuilds the strip and toolbar from the tab model's state - which
// is why the toolbar's back / forward arrows enable with no live view.
//
// The `offered` dedupe set lives here, on the tab model, not on the
// controller: it is the screen that decides whether a media link has already
// been offered, so it belongs with the screen. The sheet itself is wired in a
// later change; the tab model already carries the set.

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/browser_tab.dart';
import '../services/browser_controller.dart';
import '../utils/tv_helper.dart';
import '../widgets/browser_view.dart';
import '../widgets/tv_text_field.dart';

/// Normalizes what the user typed in the address field into an http(s) url,
/// or returns null when it is not an address.
///
/// Hosts and host:port get a scheme (a LAN server is the most likely reason to
/// open this browser at all), http(s) urls are kept, and anything else is
/// refused: there is no search engine to guess at, and sending the word
/// somewhere invented would produce an error page that reads as a bug.
///
/// Top-level and pure so the unit test exercises exactly what the field calls.
String? normalizeBrowserUrl(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  if (text.startsWith('http://') || text.startsWith('https://')) return text;
  // Any other scheme is refused: this browser speaks http(s), and pasting a
  // scheme on in front of one would produce a url no server understands.
  if (text.contains('://')) return null;
  // No scheme: accept anything that at least looks like a host.
  if (text.contains(' ')) return null;
  if (text.contains('.') || text.contains(':')) return 'https://$text';
  return null;
}

/// Opens the in-app browser at [initialUrl]. An empty url opens a blank tab,
/// which is what the home "+" row wants: the user types an address.
class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key, this.initialUrl = ''});

  final String initialUrl;

  /// The route the home "+" sheet's Browser row pushes.
  static Route<void> route({required String initialUrl}) =>
      MaterialPageRoute<void>(
        builder: (_) => BrowserScreen(initialUrl: initialUrl),
      );

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  final BrowserTabs _tabs = BrowserTabs();

  /// One live channel per open tab, by viewId. Torn down when a tab closes and
  /// when the screen closes - see [_closeTab] and [dispose].
  final Map<int, BrowserController> _controllers = <int, BrowserController>{};

  /// Load progress per tab, 0..1, for the toolbar's bar. Screen state rather
  /// than tab state because the model carries only "is loading".
  final Map<int, double> _progress = <int, double>{};

  final List<StreamSubscription<BrowserEvent>> _subscriptions =
      <StreamSubscription<BrowserEvent>>[];

  late final TextEditingController _address = TextEditingController();

  /// The url last pushed into the address field. While the user has typed
  /// something else the field is left alone, so a page that navigates on its
  /// own never eats a half-typed address.
  String _addressSynced = '';

  @override
  void initState() {
    super.initState();
    _openTab(widget.initialUrl);
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
    // Every controller the screen still holds: a tab that was never closed
    // still has a native web view, and `dispose()` is what tells it to close.
    for (final controller in _controllers.values) {
      unawaited(controller.dispose());
    }
    _controllers.clear();
    _address.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- tabs

  /// Opens a tab and selects it. A user-gesture popup lands here too.
  void _openTab(String url) {
    final tab = _tabs.add(url);
    _bind(tab);
    if (mounted) setState(() {});
  }

  /// Creates the tab's controller and subscribes to its channel.
  ///
  /// The synchronous constructor is deliberate: `BrowserController.create` is
  /// async only for API symmetry, and awaiting it would leave a frame in which
  /// the active tab has no controller to mount a view for.
  void _bind(BrowserTab tab) {
    final controller = BrowserController(tab.viewId);
    _controllers[tab.viewId] = controller;
    _subscriptions.add(controller.events.listen((event) {
      _onTabEvent(tab, event);
    }));
    // The tab's view is not mounted yet (a background tab's never is), so this
    // queues and replays when the platform view attaches.
    if (tab.url.isNotEmpty) unawaited(controller.open(tab.url));
  }

  /// Closes a tab: its controller leaves the map and is disposed, and closing
  /// the LAST tab pops the route (the design's rule, and the only way the
  /// browser screen ever ends).
  void _closeTab(BrowserTab tab) {
    final controller = _controllers.remove(tab.viewId);
    _progress.remove(tab.viewId);
    tab.offered.clear();
    _tabs.close(tab.viewId);
    // `dispose()` sends `closeTab` to the native view first, so the teardown
    // is one call. Unawaited: the native reply is not needed to unmount.
    if (controller != null) unawaited(controller.dispose());

    if (_tabs.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    _activateCurrent();
  }

  /// Selects a tab. Its view remounts from the tab's url, which is the whole
  /// reason the view carries a key: without it Flutter would match the
  /// BrowserView by position and only swap the controller, and the platform
  /// view would never be recreated.
  void _activate(BrowserTab tab) {
    if (identical(tab, _tabs.active)) return;
    _tabs.activate(tab.viewId);
    _activateCurrent();
  }

  /// Syncs the toolbar and address field to the new active tab and tells its
  /// controller to (re)load the page the tab remembers.
  void _activateCurrent() {
    final active = _tabs.active;
    final controller = _controllers[active.viewId];
    if (controller != null && active.url.isNotEmpty) {
      unawaited(controller.open(active.url));
    }
    _addressSynced = active.url;
    _address.text = active.url;
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------- events

  void _onTabEvent(BrowserTab tab, BrowserEvent event) {
    if (!mounted) return;
    switch (event) {
      case BrowserUrlChanged(:final url):
        tab.url = url;
        _progress[tab.viewId] = 0.0;
        _refreshHistoryDepth(tab);
        if (identical(tab, _tabs.active) && _address.text == _addressSynced) {
          _addressSynced = url;
          _address.text = url;
        }
      case BrowserTitleChanged(:final title):
        tab.title = title;
      case BrowserProgressChanged(:final progress):
        _progress[tab.viewId] = progress;
        // 1.0 is the page finished; anything below it is still loading.
        tab.isLoading = progress < 1.0;
      case BrowserBlockedCountChanged(:final count):
        tab.blockedCount = count;
      case BrowserPopupRequested(:final url, :final userGesture):
        // A scripted window.open with no user gesture is dropped: it is how a
        // page opens an ad in a new tab.
        if (userGesture && url.isNotEmpty) _openTab(url);
      case BrowserError(:final message):
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      case BrowserMediaDetected():
        // The Stream / Download sheet is wired in a later change, against the
        // same `tab.offered` set this screen owns.
        break;
    }
    if (mounted) setState(() {});
  }

  /// Asks the live view how deep its history is, so the arrows enable and
  /// disable from the tab rather than from a channel that is not mounted.
  Future<void> _refreshHistoryDepth(BrowserTab tab) async {
    final controller = _controllers[tab.viewId];
    if (controller == null) return;
    final back = await controller.canGoBack();
    final forward = await controller.canGoForward();
    if (!mounted || _controllers[tab.viewId] != controller) return;
    tab.canGoBack = back;
    tab.canGoForward = forward;
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------ address

  void _submitAddress(String raw) {
    final url = normalizeBrowserUrl(raw);
    if (url == null) {
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.browserAddressInvalid)),
      );
      return;
    }
    final active = _tabs.active;
    final controller = _controllers[active.viewId];
    active.url = url;
    _addressSynced = url;
    _address.text = url;
    if (controller != null) unawaited(controller.open(url));
    setState(() {});
  }

  // -------------------------------------------------------------- chrome

  @override
  Widget build(BuildContext context) {
    if (_tabs.isEmpty) {
      // Only reachable for the frame between closing the last tab and the
      // route popping; `active` throws on an empty list.
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final active = _tabs.active;
    final progress = _progress[active.viewId] ?? 0.0;

    return Scaffold(
      backgroundColor: const Color(0xFF0E0E11),
      body: SafeArea(
        child: Column(
          children: [
            _tabStrip(l10n),
            _toolbar(l10n, active, progress),
            if (active.isLoading)
              SizedBox(
                height: 3,
                child: LinearProgressIndicator(
                  value: progress > 0 && progress < 1.0 ? progress : null,
                  backgroundColor: const Color(0xFF16161A),
                  minHeight: 3,
                ),
              ),
            Expanded(
              child: ColoredBox(
                color: const Color(0xFF0E0E11),
                child: _webView(active),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _webView(BrowserTab tab) {
    final controller = _controllers[tab.viewId];
    if (controller == null) return const SizedBox.shrink();
    // The key carries the tab's viewId, so switching tabs unmounts one
    // platform view and creates another instead of reusing one.
    return BrowserView(
      key: ValueKey('browser_view_${tab.viewId}'),
      controller: controller,
    );
  }

  Widget _tabStrip(AppLocalizations l10n) {
    return Container(
      key: const ValueKey('browser_tab_strip'),
      height: 48,
      color: const Color(0xFF0E0E11),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            for (var i = 0; i < _tabs.tabs.length; i++)
              _tabChip(l10n, _tabs.tabs[i], selected: i == _tabs.activeIndex),
            IconButton(
              key: const ValueKey('browser_new_tab'),
              icon: const Icon(Icons.add, size: 20),
              tooltip: l10n.browserNewTab,
              visualDensity: VisualDensity.compact,
              onPressed: () => _openTab(''),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabChip(
    AppLocalizations l10n,
    BrowserTab tab, {
    required bool selected,
  }) {
    final title = tab.title.isNotEmpty
        ? tab.title
        : (tab.url.isNotEmpty ? tab.url : l10n.browserNewTab);
    return Padding(
      key: ValueKey('browser_tab_chip_${tab.viewId}'),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
      child: ConstrainedBox(
        // A title must never push the strip wider than the window; the strip
        // scrolls, so a long title is capped and ellipsized instead.
        constraints: const BoxConstraints(maxWidth: 180),
        child: InputChip(
          label: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
          selected: selected,
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          backgroundColor: const Color(0xFF1C1C21),
          selectedColor: Theme.of(context).colorScheme.primaryContainer,
          deleteIcon: const Icon(Icons.close, size: 16),
          deleteButtonTooltipMessage: l10n.browserCloseTab,
          onDeleted: () => _closeTab(tab),
          onSelected: (_) => _activate(tab),
        ),
      ),
    );
  }

  Widget _toolbar(
    AppLocalizations l10n,
    BrowserTab active,
    double progress,
  ) {
    final controller = _controllers[active.viewId];
    return Container(
      key: const ValueKey('browser_toolbar'),
      color: const Color(0xFF16161A),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back, size: 20),
            tooltip: l10n.browserGoBack,
            visualDensity: VisualDensity.compact,
            onPressed: active.canGoBack
                ? () => unawaited(controller?.goBack())
                : null,
          ),
          IconButton(
            icon: const Icon(Icons.arrow_forward, size: 20),
            tooltip: l10n.browserGoForward,
            visualDensity: VisualDensity.compact,
            onPressed: active.canGoForward
                ? () => unawaited(controller?.goForward())
                : null,
          ),
          IconButton(
            icon: const Icon(Icons.refresh, size: 20),
            tooltip: l10n.browserReload,
            visualDensity: VisualDensity.compact,
            onPressed: active.url.isEmpty
                ? null
                : () => unawaited(controller?.reload()),
          ),
          if (active.blockedCount > 0)
            Tooltip(
              message: l10n.browserBlocked(active.blockedCount),
              child: Padding(
                padding: const EdgeInsets.only(left: 2, right: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.shield_outlined,
                        size: 16, color: Colors.white54),
                    const SizedBox(width: 3),
                    Text(
                      '${active.blockedCount}',
                      style: const TextStyle(
                          fontSize: 12, color: Colors.white54),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(width: 4),
          Expanded(child: _addressField(l10n)),
        ],
      ),
    );
  }

  Widget _addressField(AppLocalizations l10n) {
    final decoration = InputDecoration(
      hintText: l10n.browserAddressHint,
      hintStyle: const TextStyle(fontSize: 13),
      isDense: true,
      filled: true,
      fillColor: const Color(0xFF232329),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    );
    // Never auto-focuses: a focus in the address field at open is what opens
    // the on-screen keyboard over the tab strip, and on TV it is the IME that
    // swallows the D-pad.
    if (isTvMode(context)) {
      // TV gets the skipTraversal wrapper: its outer node is the D-pad target
      // and OK summons the keyboard (see lib/widgets/tv_text_field.dart).
      return TvTextField(
        controller: _address,
        autofocus: false,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.go,
        autocorrect: false,
        enableSuggestions: false,
        decoration: decoration,
        onSubmitted: _submitAddress,
      );
    }
    return TextField(
      controller: _address,
      autofocus: false,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.go,
      autocorrect: false,
      enableSuggestions: false,
      style: const TextStyle(fontSize: 13),
      decoration: decoration,
      onSubmitted: _submitAddress,
    );
  }
}