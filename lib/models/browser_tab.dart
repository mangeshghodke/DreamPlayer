// The in-app browser's tab model: which tabs are open, which one is showing,
// and the state each one would need to be restored.
//
// ONLY THE SELECTED TAB MOUNTS ITS WEB VIEW, so this carries the state a
// remounted view reloads from - url, title, blocked count, history depth.
// Carrying N live web views would put N browsers' memory next to the 4K
// decoder pressure this app already survives on a 192 MB heap, and a hybrid
// composition platform view is created and destroyed with its Flutter widget.
// Switching tabs therefore reloads the selected tab's view from its url
// (scroll position is not preserved in v1).
//
// The model is deliberately inert: no channels, no web view, no persistence.
// It is plain state the tab strip UI and the per-tab controller
// (`lib/services/browser_controller.dart`) read and write, which is what makes
// it unit-testable on the VM with no plugin registered.

/// One open tab in the in-app browser.
class BrowserTab {
  BrowserTab({required this.viewId, required this.url})
      : title = '',
        isLoading = false,
        canGoBack = false,
        canGoForward = false,
        blockedCount = 0,
        offered = <String>{};

  /// The web view's id, handed out once and never reused: it names the tab's
  /// platform view and its `dreamplayer/browser_<id>` channel, and the native
  /// view for a closed tab outlives the close.
  final int viewId;

  /// The url the tab would reload from when it is next selected.
  String url;

  /// The page's title once one is known; empty on a fresh tab.
  String title;

  /// True while the tab's page is loading, for the tab strip and the
  /// toolbar's progress bar.
  bool isLoading;

  /// History depth, so back / forward enable without a live web view.
  bool canGoBack;
  bool canGoForward;

  /// Requests the ad-block filter has refused on this tab, shown in the UI.
  int blockedCount;

  /// Media urls already offered on this page, so one replay of the same
  /// request cannot raise the Stream / Download sheet twice. Same shape as
  /// `classifyMediaUrl`'s `alreadyOffered`.
  Set<String> offered;
}

/// The open tabs, in strip order, and which one is selected.
class BrowserTabs {
  /// Open tabs, oldest first. The list is exposed because the tab strip
  /// renders it directly and closes a tab by id through [close].
  final List<BrowserTab> tabs = <BrowserTab>[];

  /// Index into [tabs] of the selected tab. Clamped by [close] so it always
  /// points at a live tab (or 0 when none is left).
  int activeIndex = 0;

  /// The selected tab. Reading this with no tab open throws, which is the
  /// caller's signal to close the browser screen - see [isEmpty].
  BrowserTab get active => tabs[activeIndex];

  /// True when no tab is left, which closes the browser screen.
  bool get isEmpty => tabs.isEmpty;

  /// The next view id to hand out. STATIC, so it is process-wide: a view id
  /// names the tab's platform view AND its `dreamplayer/browser_<id>` channel,
  /// and a browser screen that closed and one that just opened can both be
  /// alive during a route transition. Flutter does not guarantee the first
  /// one's channels are torn down before the second one's `initState` runs, so
  /// a per-instance counter would hand both screens the same channel name.
  static int _nextViewId = 1;

  /// Opens a tab at the end of the strip and selects it. This is the popup
  /// path too: a user-gesture popup becomes a new tab, while a scripted
  /// `window.open` with no gesture never reaches here.
  BrowserTab add(String url) {
    final tab = BrowserTab(viewId: _nextViewId, url: url);
    _nextViewId++;
    tabs.add(tab);
    activeIndex = tabs.length - 1;
    return tab;
  }

  /// Closes the tab with [viewId], keeping the selected tab's identity: a tab
  /// closed to the LEFT of the selected one shifts the selection down with the
  /// list, so it still points at the same tab; a tab closed to the right leaves
  /// the selection alone; and closing the selected tab itself selects the tab
  /// that took its place (the next one, or the previous one when the closed tab
  /// was last), by the same clamp into the shorter list.
  void close(int viewId) {
    final index = tabs.indexWhere((tab) => tab.viewId == viewId);
    if (index < 0) return;
    tabs.removeAt(index);
    if (index < activeIndex) {
      activeIndex--;
    } else {
      final last = tabs.length - 1;
      if (activeIndex > last) activeIndex = last < 0 ? 0 : last;
    }
  }

  /// Selects the tab with [viewId] and returns it, or returns null (and
  /// changes nothing) when no such tab is open.
  BrowserTab? activate(int viewId) {
    final index = tabs.indexWhere((tab) => tab.viewId == viewId);
    if (index < 0) return null;
    activeIndex = index;
    return tabs[index];
  }
}