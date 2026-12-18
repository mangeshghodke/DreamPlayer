import 'package:flutter_test/flutter_test.dart';

import 'package:dream_player/models/browser_tab.dart';

void main() {
  group('BrowserTabs add', () {
    test('tabs are added at the end and the new one becomes active', () {
      final tabs = BrowserTabs();

      final first = tabs.add('https://a.example/');
      final second = tabs.add('https://b.example/');

      expect(tabs.tabs, <BrowserTab>[first, second]);
      expect(tabs.tabs.length, 2);
      expect(tabs.activeIndex, 1);
      expect(tabs.active, same(second));
      expect(tabs.isEmpty, isFalse);
    });

    test('a new tab starts blank - unloaded, no history, no offers', () {
      final tab = BrowserTabs().add('https://a.example/watch');

      expect(tab.url, 'https://a.example/watch');
      expect(tab.title, '');
      expect(tab.isLoading, isFalse);
      expect(tab.canGoBack, isFalse);
      expect(tab.canGoForward, isFalse);
      expect(tab.blockedCount, 0);
      expect(tab.offered, isEmpty);
    });

    test('each tab keeps its own state - one tab\'s offers and blocks are not another\'s', () {
      final tabs = BrowserTabs();

      final loaded = tabs.add('https://a.example/');
      loaded.blockedCount = 7;
      loaded.offered.add('https://a.example/a.mkv');

      final other = tabs.add('https://b.example/');

      expect(other.blockedCount, 0);
      expect(other.offered, isEmpty);
      expect(tabs.active, same(other));
    });

    test('each tab gets a distinct viewId', () {
      final tabs = BrowserTabs();

      final ids = <int>{};
      for (var i = 0; i < 12; i++) {
        ids.add(tabs.add('https://a.example/$i').viewId);
      }

      expect(ids.length, 12);
    });

    test('a viewId is never recycled - a closed tab\'s id stays taken', () {
      final tabs = BrowserTabs();

      final closed = tabs.add('https://a.example/');
      tabs.close(closed.viewId);
      final reopened = tabs.add('https://b.example/');

      // The native view for the closed tab is still tearing down, so its
      // channel name must not be handed to the next tab.
      expect(reopened.viewId, isNot(closed.viewId));
    });

    test('view ids are process-wide, so a new BrowserTabs never reuses one', () {
      // The channel each id names is process-wide too: a browser screen that
      // closed and one that just opened could both be alive during a route
      // transition, and Flutter does not guarantee the first one's channels
      // are torn down before the second one's initState runs. A per-instance
      // counter would hand both screens the same `dreamplayer/browser_1`.
      final first = BrowserTabs();
      final closed = first.add('https://a.example/');

      final second = BrowserTabs();
      final reopened = second.add('https://b.example/');

      expect(reopened.viewId, greaterThan(closed.viewId));
    });
  });

  group('BrowserTabs close', () {
    test('closing a non-active tab keeps the active index pointing at the same tab', () {
      final tabs = BrowserTabs();

      final first = tabs.add('https://a.example/');
      final middle = tabs.add('https://b.example/');
      final last = tabs.add('https://c.example/');
      expect(tabs.activeIndex, 2);

      tabs.close(first.viewId);

      expect(tabs.tabs, <BrowserTab>[middle, last]);
      expect(tabs.activeIndex, 1);
      expect(tabs.active, same(last));
    });

    test('closing a tab to the left of the active middle tab keeps the middle tab active', () {
      final tabs = BrowserTabs();

      final first = tabs.add('https://a.example/');
      final middle = tabs.add('https://b.example/');
      final last = tabs.add('https://c.example/');
      tabs.activate(middle.viewId);
      expect(tabs.activeIndex, 1);

      tabs.close(first.viewId);

      expect(tabs.tabs, <BrowserTab>[middle, last]);
      expect(tabs.activeIndex, 0);
      expect(tabs.active, same(middle));
    });

    test('closing the active middle tab selects the tab after it', () {
      final tabs = BrowserTabs();

      final first = tabs.add('https://a.example/');
      final middle = tabs.add('https://b.example/');
      final last = tabs.add('https://c.example/');
      tabs.activate(middle.viewId);

      tabs.close(middle.viewId);

      expect(tabs.tabs, <BrowserTab>[first, last]);
      expect(tabs.activeIndex, 1);
      expect(tabs.active, same(last));
    });

    test('closing the active last tab moves the active index back', () {
      final tabs = BrowserTabs();

      tabs.add('https://a.example/');
      tabs.add('https://b.example/');
      final last = tabs.add('https://c.example/');

      tabs.close(last.viewId);

      expect(tabs.tabs.length, 2);
      expect(tabs.activeIndex, 1);
      expect(tabs.active.url, 'https://b.example/');
    });

    test('closing the active first tab keeps the index inside the list', () {
      final tabs = BrowserTabs();

      final first = tabs.add('https://a.example/');
      final second = tabs.add('https://b.example/');
      tabs.close(first.viewId);

      expect(tabs.tabs, <BrowserTab>[second]);
      expect(tabs.activeIndex, 0);
      expect(tabs.active, same(second));
    });

    test('closing the last tab empties the model (the screen closes)', () {
      final tabs = BrowserTabs();

      final only = tabs.add('https://a.example/');
      tabs.close(only.viewId);

      expect(tabs.tabs, isEmpty);
      expect(tabs.isEmpty, isTrue);
      // The index stays usable so the next tab can be added without a reset.
      expect(tabs.activeIndex, 0);
    });

    test('closing an unknown view id changes nothing', () {
      final tabs = BrowserTabs();

      final only = tabs.add('https://a.example/');
      tabs.close(4242);

      expect(tabs.tabs, <BrowserTab>[only]);
      expect(tabs.activeIndex, 0);
      expect(tabs.active, same(only));
    });
  });

  group('BrowserTabs activate', () {
    test('activating a tab by id returns it, or null when unknown', () {
      final tabs = BrowserTabs();

      final first = tabs.add('https://a.example/');
      tabs.add('https://b.example/');

      expect(tabs.activate(first.viewId), same(first));
      expect(tabs.active, same(first));
      expect(tabs.activeIndex, 0);

      expect(tabs.activate(424242), isNull);
      expect(tabs.active, same(first));
      expect(tabs.activeIndex, 0);
    });
  });
}