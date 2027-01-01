import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:dream_player/services/entitlements.dart';
import 'package:dream_player/services/iap_logger.dart';

/// Shows the paywall sheet. Returns true if the user purchased successfully.
///
/// Shows on Android only when `debugFreeUser` override is active (debug builds).
///
/// [closeOnEntitlement] - close the sheet by itself when the entitlement
/// arrives. That is right for a GATE (a premium feature was tapped while the
/// store had not answered yet: the paywall must not stay in front of a
/// paying user) and wrong for a sheet the user opened ON PURPOSE to use the
/// Restore button - that one closed itself instantly and left the customer
/// with nothing to tap (seen in the iPad log, build 67: two "Restore
/// Purchases" taps, two instantly closed sheets).
Future<bool> showPaywall(BuildContext context,
    {bool closeOnEntitlement = true}) async {
  final e = Entitlements.instance;
  if (defaultTargetPlatform == TargetPlatform.android && !e.debugFreeUser) {
    IapLog.instance.log('PAYWALL', 'showPaywall: android non-debug, returning false');
    return false;
  }
  if (defaultTargetPlatform != TargetPlatform.android &&
      !e.effectivePaywallEnabled) {
    IapLog.instance.log('PAYWALL', 'showPaywall: iOS but paywall not enabled, returning false');
    return false;
  }
  IapLog.instance.log('PAYWALL', 'showPaywall: opening sheet, isAdvanced=${e.isAdvanced}, trialActive=${e.trialActive}');
  // User request 2027-01-01: the paywall opened bottom-to-top all the way to
  // the status bar; it must be a HALF-SCREEN sheet instead. A bottom-anchored
  // sheet at half the screen height can never reach the status-bar zone, so
  // the overlap is gone by construction.
  //
  // The ambient MediaQuery is still captured OUTSIDE the route and restated
  // inside the builder: showModalBottomSheet's default useSafeArea=false
  // strips the top padding (MediaQuery.removePadding), and the features sheet
  // opened from this one's info button captures the ambient from HERE - it
  // needs the real values to restate for its own route. No text fields live
  // in this sheet, so freezing the captured viewInsets is safe.
  final ambientMediaQuery = MediaQuery.of(context);
  final result = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: const Color(0xFF1C1C1E),
    isScrollControlled: true,
    // The cap reads the size from the BUILDER's context, not from the captured
    // ambient: removePadding preserves size, so this is the real window height
    // in production AND in tests (a test wrapper may restate only padding,
    // leaving the captured ambient's size at zero).
    builder: (sheetContext) => MediaQuery(
      data: ambientMediaQuery,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.5,
        ),
        child: PaywallSheet(closeOnEntitlement: closeOnEntitlement),
      ),
    ),
  );
  IapLog.instance.log('PAYWALL', 'showPaywall: sheet closed, result=$result');
  return result ?? false;
}

/// Feature list shown in the "What's included" popup.
const _kFeatures = [
  'Dolby Vision & HDR10+ playback',
  'HDR10 & HLG passthrough',
  'Spatial audio (AirPods Pro & compatible devices)',
  'Night mode',
  'Video upscaling (MetalFX, iOS 26+)',
  'Subtitle styling (size, color, outline, delay)',
  'Playback speed control (0.25×–2×, incl. press-and-hold 2×)',
  'A-B loop',
  'Sleep timer',
  'Download to device',
  'OpenSubtitles online search',
  'Priority updates & support',
];

class PaywallSheet extends StatefulWidget {
  const PaywallSheet({super.key, this.closeOnEntitlement = true});

  /// Whether the sheet closes itself when the entitlement arrives.
  ///
  /// False for a sheet the user opened on purpose (the "Restore Purchases"
  /// row) - it must stay up so the Restore button can be used.
  final bool closeOnEntitlement;

  @override
  State<PaywallSheet> createState() => _PaywallSheetState();
}

class _PaywallSheetState extends State<PaywallSheet> {
  bool _loading = true;
  String? _purchasingId;
  List<ProductDetails> _products = [];
  String? _error;
  Timer? _timer;
  VoidCallback? _entitlementListener;

  /// Guards against popping twice: the entitlement listener and the buy /
  /// restore flows can both decide the sheet is done.
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    IapLog.instance.log('PAYWALL', 'initState: starting purchase listener + loading products');
    // Start listening to the purchase stream so pending purchases and
    // restores are picked up even if they complete before _buy fires.
    Entitlements.instance.startPurchaseListener();
    _loadProducts();
    // Tick every second to update the trial countdown live.
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    // The entitlement can arrive while the sheet is open: StoreKit re-delivers
    // the purchase history after an install/update/reinstall, a purchase can
    // complete on another device, or a restore can land. When it does, the
    // sheet must get out of the way instead of leaving a paywall in front of
    // a paying user.
    _entitlementListener = () {
      if (!mounted) return;
      if (Entitlements.instance.isAdvanced) {
        if (!widget.closeOnEntitlement) {
          // The user opened this sheet on purpose (to use Restore) - it stays.
          IapLog.instance.log(
              'PAYWALL', 'entitlement arrived - keeping the sheet open');
          setState(() {});
          return;
        }
        IapLog.instance.log('PAYWALL', 'entitlement arrived - closing the sheet');
        _closeWith(true);
      } else {
        setState(() {});
      }
    };
    Entitlements.instance.addListener(_entitlementListener!);
    // The entitlement can also arrive BETWEEN the gate's check and this
    // sheet opening (the store answered in that window) - then nothing
    // notifies the listener, so the sheet would sit in front of a paying
    // user. Check once the first frame is up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (Entitlements.instance.isAdvanced) {
        if (!widget.closeOnEntitlement) {
          IapLog.instance.log(
            'PAYWALL',
            'entitlement was already there - keeping the sheet open',
          );
          return;
        }
        IapLog.instance.log(
          'PAYWALL',
          'entitlement was already there when the sheet opened - closing it',
        );
        _closeWith(true);
      }
    });
  }

  /// Closes the sheet once, with [result].
  void _closeWith(bool result) {
    if (_closed) return;
    _closed = true;
    if (mounted) Navigator.of(context).pop(result);
  }

  @override
  void dispose() {
    _timer?.cancel();
    final listener = _entitlementListener;
    if (listener != null) Entitlements.instance.removeListener(listener);
    _entitlementListener = null;
    // The purchase listener is NOT stopped here: it is started at app launch
    // (Apple: the transaction listener must run "as soon as your app
    // launches") so StoreKit's re-delivery after an install/update/reinstall
    // is never missed. Stopping it when the paywall closed would put the
    // plan back behind a Restore Purchases tap.
    super.dispose();
  }

  Future<void> _loadProducts() async {
    try {
      IapLog.instance.log('PAYWALL', '_loadProducts: checking store availability');
      final available = await InAppPurchase.instance.isAvailable();
      IapLog.instance.log('PAYWALL', 'store available=$available');
      if (!mounted) return;
      if (!available) {
        IapLog.instance.log('PAYWALL', 'store NOT available, showing error');
        setState(() {
          _error = 'Store unavailable';
          _loading = false;
        });
        return;
      }
      const ids = {
        'dp_premium_monthly_2026',
        'dp_premium_yearly_2026',
        'dp_premium_lifetime_2026',
      };
      IapLog.instance.log('PAYWALL', 'querying products: $ids');
      final response =
          await InAppPurchase.instance.queryProductDetails(ids);
      IapLog.instance.log('PAYWALL', 'query returned ${response.productDetails.length} products: ${response.productDetails.map((p) => '${p.id}(rawPrice=${p.rawPrice}, price=${p.price})').join(', ')}');
      if (!mounted) return;
      final found = response.productDetails.toList();
      const order = {
        'dp_premium_lifetime_2026': 0,
        'dp_premium_yearly_2026': 1,
        'dp_premium_monthly_2026': 2,
      };
      const placeholderPrices = {
        'dp_premium_lifetime_2026': r'$49.99',
        'dp_premium_yearly_2026': r'$14.99',
        'dp_premium_monthly_2026': r'$1.99',
      };
      final products = <ProductDetails>[];
      for (final id in order.keys) {
        final match = found.where((p) => p.id == id);
        if (match.isNotEmpty) {
          products.add(match.first);
        } else {
          IapLog.instance.log('PAYWALL', 'MISSING product: $id - using placeholder');
          products.add(ProductDetails(
            id: id,
            title: id,
            description: '',
            price: placeholderPrices[id] ?? '',
            rawPrice: 0,
            currencyCode: 'INR',
          ));
        }
      }
      if (!mounted) return;
      setState(() {
        _products = products;
        _loading = false;
      });
      IapLog.instance.log('PAYWALL', '_loadProducts done: ${products.map((p) => '${p.id}(rawPrice=${p.rawPrice})').join(', ')}');
    } catch (e, st) {
      IapLog.instance.log('PAYWALL', '_loadProducts ERROR: $e\n$st');
      if (!mounted) return;
      setState(() {
        _error = 'Failed to load products';
        _loading = false;
      });
    }
  }

  bool _isPlaceholder(ProductDetails p) => p.rawPrice == 0;

  Future<void> _buy(ProductDetails product) async {
    IapLog.instance.log('BUY', 'TAPPED product: id=${product.id}, rawPrice=${product.rawPrice}, price=${product.price}, isPlaceholder=${_isPlaceholder(product)}, purchasingId=$_purchasingId');
    if (_purchasingId != null || _isPlaceholder(product)) {
      IapLog.instance.log('BUY', 'BLOCKED: purchasingId=$_purchasingId, isPlaceholder=${_isPlaceholder(product)}');
      return;
    }
    setState(() {
      _purchasingId = product.id;
      _error = null;
    });
    Entitlements.instance.resetPurchaseFailed();
    Entitlements.instance.setExpectedProduct(product.id);
    IapLog.instance.log('BUY', 'setExpectedProduct(${product.id}), starting purchase listener');
    Entitlements.instance.startPurchaseListener();
    try {
      // Sweep unfinished transactions BEFORE the purchase - per Apple's
      // docs, unfinished transactions short-circuit Product.purchase()
      // (StoreKit returns the existing unfinished transaction instead of
      // displaying the confirmation sheet). Finishing them first
      // guarantees the Apple sheet appears for every buy tap.
      final swept = await Entitlements.instance.sweepUnfinishedTransactions();
      IapLog.instance.log('BUY', 'pre-purchase sweep finished $swept unfinished transaction(s)');
      final param = PurchaseParam(productDetails: product);
      IapLog.instance.log('BUY', 'calling buyNonConsumable... (Apple confirmation sheet should appear)');
      // Mark buy initiated BEFORE the call - StoreKit can deliver the purchase
      // update synchronously during the call, before buyNonConsumable returns.
      Entitlements.instance.markBuyInitiated();
      final launched = await InAppPurchase.instance.buyNonConsumable(purchaseParam: param);
      IapLog.instance.log('BUY', 'buyNonConsumable returned: $launched');
      if (!launched) {
        IapLog.instance.log('BUY', 'buyNonConsumable returned false - could not start purchase');
        Entitlements.instance.clearBuyInitiated();
        if (!mounted) return;
        setState(() { _purchasingId = null; _error = 'Could not start purchase'; });
        return;
      }
      // Wait for Entitlements singleton to flip (max 15 s, then assume cancelled).
      IapLog.instance.log('BUY', 'waiting for Entitlements to flip (max 15s)...');
      final completer = Completer<void>();
      void listener() {
        if (Entitlements.instance.isAdvanced && !completer.isCompleted) {
          IapLog.instance.log('BUY', 'listener: isAdvanced=true → completing');
          completer.complete();
        } else if (Entitlements.instance.purchaseFailed && !completer.isCompleted) {
          IapLog.instance.log('BUY', 'listener: purchaseFailed=true → completing');
          completer.complete();
        } else if (Entitlements.instance.purchaseCanceled && !completer.isCompleted) {
          IapLog.instance.log('BUY', 'listener: purchaseCanceled=true → completing');
          completer.complete();
        }
      }
      Entitlements.instance.addListener(listener);
      // Race check: the purchaseStream listener (active from initState) may have
      // already delivered the update and set a flag BEFORE we got here.
      if (!completer.isCompleted) {
        if (Entitlements.instance.isAdvanced) {
          IapLog.instance.log('BUY', 'RACE: isAdvanced already true - completing immediately');
          completer.complete();
        } else if (Entitlements.instance.purchaseCanceled) {
          IapLog.instance.log('BUY', 'RACE: purchaseCanceled already true - completing immediately');
          completer.complete();
        } else if (Entitlements.instance.purchaseFailed) {
          IapLog.instance.log('BUY', 'RACE: purchaseFailed already true - completing immediately');
          completer.complete();
        }
      }
      try {
        await completer.future.timeout(const Duration(seconds: 30));
        IapLog.instance.log('BUY', 'completer resolved, isAdvanced=${Entitlements.instance.isAdvanced}');
      } on TimeoutException {
        IapLog.instance.log('BUY', 'TIMEOUT after 30s, isAdvanced=${Entitlements.instance.isAdvanced}, purchaseCanceled=${Entitlements.instance.purchaseCanceled}');
      } finally {
        Entitlements.instance.removeListener(listener);
      }
      if (Entitlements.instance.isAdvanced) {
        IapLog.instance.log('BUY', 'SUCCESS → popping with true');
        Entitlements.instance.clearBuyInitiated();
        _closeWith(true);
      } else if (!mounted) {
        IapLog.instance.log('BUY', 'not mounted, returning');
        Entitlements.instance.clearBuyInitiated();
        return;
      } else {
        IapLog.instance.log('BUY', 'FAILED → showing Purchase cancelled');
        Entitlements.instance.clearBuyInitiated();
        setState(() { _purchasingId = null; _error = 'Purchase cancelled'; });
      }
    } catch (e, st) {
      IapLog.instance.log('BUY', 'EXCEPTION: $e\n$st');
      Entitlements.instance.clearBuyInitiated();
      if (!mounted) return;
      if (e.toString().contains('storekit_duplicate_product_object')) {
        setState(() { _purchasingId = null; _error = 'You already own this product. Please wait a moment and try again.'; });
      } else {
        setState(() { _purchasingId = null; _error = 'Purchase failed'; });
      }
    }
  }

  Future<void> _startTrial() async {
    IapLog.instance.log('TRIAL', '_startTrial called');
    await Entitlements.instance.startTrial();
    IapLog.instance.log('TRIAL', 'trial started, trialActive=${Entitlements.instance.trialActive}');
    if (mounted) setState(() {});
  }

  void _showFeatures() {
    // Same safe-area fix as showPaywall: this sheet's context sits inside the
    // paywall route, whose MediaQuery was already restated there - capture it
    // and restate it again for THIS route, or the features sheet's SafeArea
    // is stripped of its top padding the same way (title under the status bar).
    final ambientMediaQuery = MediaQuery.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      isScrollControlled: true,
      builder: (_) => MediaQuery(
        data: ambientMediaQuery,
        child: const _FeaturesSheet(),
      ),
    );
  }

  void _showRestoreDialog() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1C1C1E),
        title: const Text('Restore Purchases',
            style: TextStyle(color: Colors.white)),
        content: const Text(
          'This will restore any previously purchased '
          'subscriptions or lifetime purchases from your '
          'Apple ID. No charge will be made.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel',
                style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.of(context).pop();
              _restorePurchases();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.greenAccent,
              foregroundColor: Colors.black87,
            ),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
  }

  Future<void> _restorePurchases() async {
    IapLog.instance.log('RESTORE', '_restorePurchases called from paywall');
    final messenger = ScaffoldMessenger.of(context);
    Entitlements.instance.startPurchaseListener();
    // The verdict comes from the store scan inside restorePurchases() - never
    // from the cached flag, which was saying "Active" on the very sheet this
    // button was pressed on.
    ({bool restored, bool storeEmpty}) outcome;
    try {
      outcome = await Entitlements.instance.restorePurchases();
    } catch (e) {
      // A dead store (plugin/channel error) must not crash the Restore tap.
      IapLog.instance.log('RESTORE', 'restorePurchases threw: $e');
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Restore failed - try again later')),
      );
      return;
    }
    IapLog.instance.log(
      'RESTORE',
      'after wait: isAdvanced=${Entitlements.instance.isAdvanced} '
      'restored=${outcome.restored} storeEmpty=${outcome.storeEmpty}',
    );
    if (!mounted) return;
    setState(() {});
    if (outcome.restored) {
      IapLog.instance.log('RESTORE', 'SUCCESS → Purchase restored!');
      messenger.showSnackBar(
        const SnackBar(content: Text('Purchase restored!')),
      );
      _closeWith(true);
    } else {
      IapLog.instance.log('RESTORE', 'NOT restored → No previous purchase found');
      messenger.showSnackBar(
        const SnackBar(content: Text('No previous purchase found')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = Entitlements.instance;
    final entitled = e.isAdvanced;
    final trialActive = e.trialActive;
    final trialRemaining = e.trialRemaining;
    final trialStarted = e.trialStarted;

    // Two things this body has to survive, and neither worked before
    // (user report 2026-12-11: "paywall is open which is 7 days free trial, it
    // has overflowed by bottom error", "when in landscape mode it shows
    // error"):
    //
    // 1. A LANDSCAPE window. The sheet is ~600dp of fixed content (title,
    //    blurb, trial block, three product tiles, restore, legal, links) in a
    //    ~393dp window, so a bare Column threw a RenderFlex overflow. The body
    //    is now a scroll view with a min-height constraint, exactly like the
    //    trial intro: it fills a tall window and scrolls a short one.
    // 2. A store that returns nothing. With the products missing (Android
    //    debug, or the store unavailable) the middle of the sheet collapsed
    //    and Restore Purchases floated up directly under the premium title -
    //    on iOS the products always load, so it looked fine there and nobody
    //    noticed. The footer is now its own group, pushed to the bottom of the
    //    sheet, so it sits below the content on every build.
    //
    // No Spacer: a flex child in a scroll view's unbounded height is itself an
    // error. `spaceBetween` across exactly two groups needs no flex child and
    // distributes only the slack between them.
    //
    // top:false - the sheet is capped at half the screen (showPaywall) and is
    // bottom-anchored, so it can never reach the status-bar zone; inset the
    // top anyway and the half-screen sheet would carry a 59pt dead strip. The
    // bottom inset (home indicator) still applies - removePadding only strips
    // the top.
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // ── Content ──────────────────────────────────────
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Title row.
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Unlock DreamPlayer Premium',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: _showFeatures,
                            icon: const Icon(Icons.info_outline,
                                color: Colors.white54, size: 22),
                            tooltip: "What's included",
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Dolby Vision, HDR10+, subtitle styling, A-B loop,\nsleep timer, downloads, and more.',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                      const SizedBox(height: 16),

                      // ── Free Trial Block ──────────────────────────
                      // Always visible when the user is not entitled.
                      if (!entitled)
                        _buildTrialBlock(
                            trialActive, trialStarted, trialRemaining),

                      const SizedBox(height: 12),

                      // ── Product Tiles ───────────────────────────
                      if (_loading)
                        const Center(
                            child: CircularProgressIndicator(
                                color: Colors.white))
                      else if (_error != null)
                        Text(_error!,
                            style: const TextStyle(
                                color: Colors.redAccent, fontSize: 13))
                      else
                        ..._products
                            .where((p) =>
                                // Hide subscriptions when lifetime is active.
                                !(entitled &&
                                    e.activeProductId ==
                                        'dp_premium_lifetime_2026' &&
                                    p.id != 'dp_premium_lifetime_2026'))
                            .map((p) => _ProductTile(
                                  product: p,
                                  purchasing: _purchasingId == p.id,
                                  activeProduct:
                                      entitled ? e.activeProductId : null,
                                  isPlaceholder: _isPlaceholder(p),
                                  onTap: () => _buy(p),
                                )),

                      const SizedBox(height: 12),

                      // Debug-only: simulate purchase on Android.
                      if (kDebugMode &&
                          defaultTargetPlatform == TargetPlatform.android) ...
                        [
                          const Divider(color: Colors.white12, height: 1),
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: TextButton.icon(
                              style: TextButton.styleFrom(
                                  foregroundColor: Colors.greenAccent),
                              onPressed: () async {
                                await Entitlements.instance
                                    .setDebugFreeUser(false);
                                if (!mounted) return;
                                _closeWith(true);
                              },
                              icon: const Icon(Icons.check_circle_outline),
                              label: const Text('Simulate purchase (debug)'),
                            ),
                          ),
                        ],
                    ],
                  ),

                  // ── Footer: always at the bottom of the sheet ────
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // iOS-only: redeem a subscription offer code (giveaway)
                      // through Apple's native sheet. Android is free and has
                      // no paywall, so the entry is absent there.
                      if (defaultTargetPlatform == TargetPlatform.iOS)
                        Center(
                          child: TextButton(
                            onPressed: _purchasingId != null
                                ? null
                                : () =>
                                    Entitlements.instance.redeemOfferCode(),
                            child: const Text('Redeem code',
                                style: TextStyle(color: Colors.white54)),
                          ),
                        ),
                      Center(
                        child: TextButton(
                          onPressed: _purchasingId != null
                              ? null
                              : () => _showRestoreDialog(),
                          child: const Text('Restore Purchases',
                              style: TextStyle(color: Colors.white54)),
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Center(
                        child: Text(
                          'Subscriptions auto-renew. Cancel anytime in your Apple ID settings.',
                          style: TextStyle(
                              color: Colors.white38, fontSize: 11),
                          textAlign: TextAlign.center,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Center(
                        child: Wrap(
                          spacing: 8,
                          children: [
                            GestureDetector(
                              onTap: () => launchUrl(
                                Uri.parse(
                                    'https://dreamplayer.isroot.in/terms'),
                                mode: LaunchMode.externalApplication,
                              ),
                              child: const Text(
                                'Terms of Use',
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                            const Text('·',
                                style: TextStyle(
                                    color: Colors.white38, fontSize: 11)),
                            GestureDetector(
                              onTap: () => launchUrl(
                                Uri.parse(
                                    'https://dreamplayer.isroot.in/privacy'),
                                mode: LaunchMode.externalApplication,
                              ),
                              child: const Text(
                                'Privacy Policy',
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTrialBlock(
      bool trialActive, DateTime? trialStarted, Duration trialRemaining) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: trialActive
            ? Colors.greenAccent.withValues(alpha: 0.08)
            : Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: trialActive
              ? Colors.greenAccent.withValues(alpha: 0.3)
              : Colors.white.withValues(alpha: 0.1),
          width: 1,
        ),
      ),
      child: trialActive
          ? _buildTrialActive(trialRemaining)
          : (trialStarted != null && !trialActive
              ? _buildTrialExpired()
              : _buildTrialNotStarted()),
    );
  }

  Widget _buildTrialExpired() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.timer_off,
                color: Colors.white.withValues(alpha: 0.5), size: 20),
            const SizedBox(width: 8),
            // Flexible: without it the header text cannot shrink, so a narrow
            // window or a large text scale pushes it past the sheet's edge.
            const Expanded(
              child: Text(
                '7-Day Free Trial Ended',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Your free trial has ended.\nYou can subscribe to unlock all premium features, or continue using the app with the basic experience.',
          style: TextStyle(color: Colors.white60, fontSize: 13, height: 1.4),
        ),
      ],
    );
  }

  Widget _buildTrialNotStarted() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.free_breakfast,
                color: Colors.greenAccent.withValues(alpha: 0.8), size: 20),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                '7-Day Free Trial',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Try all premium features free for 7 days.\nNo charge until the trial ends.',
          style: TextStyle(color: Colors.white60, fontSize: 13, height: 1.4),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: _purchasingId != null ? null : _startTrial,
            style: TextButton.styleFrom(
              backgroundColor: Colors.greenAccent,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text(
              'Start Free Trial',
              style: TextStyle(
                color: Colors.black87,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTrialActive(Duration remaining) {
    final days = remaining.inDays;
    final hours = remaining.inHours % 24;
    final minutes = remaining.inMinutes % 60;
    final seconds = remaining.inSeconds % 60;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.check_circle,
                color: Colors.greenAccent.withValues(alpha: 0.9), size: 20),
            const SizedBox(width: 8),
            // This one is long enough to overflow a portrait phone on its own,
            // so the Expanded is load-bearing, not defensive.
            const Expanded(
              child: Text(
                'Free Trial Active - All Features Unlocked',
                style: TextStyle(
                  color: Colors.greenAccent,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // Countdown timer
        Row(
          children: [
            _countdownUnit(days, 'DAYS'),
            const SizedBox(width: 6),
            _countdownSeparator(),
            const SizedBox(width: 6),
            _countdownUnit(hours, 'HRS'),
            const SizedBox(width: 6),
            _countdownSeparator(),
            const SizedBox(width: 6),
            _countdownUnit(minutes, 'MIN'),
            const SizedBox(width: 6),
            _countdownSeparator(),
            const SizedBox(width: 6),
            _countdownUnit(seconds, 'SEC'),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'Subscribe before the trial ends to keep premium access. All subscription and Lifetime options are still available below.',
          style: TextStyle(color: Colors.white60, fontSize: 12, height: 1.4),
        ),
      ],
    );
  }

  Widget _countdownUnit(int value, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.greenAccent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value.toString().padLeft(2, '0'),
            style: const TextStyle(
              color: Colors.greenAccent,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              color: Colors.greenAccent.withValues(alpha: 0.6),
              fontSize: 8,
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
            ),
          ),
        ],
      ),
    );
  }

  Widget _countdownSeparator() {
    return Text(':',
        style: TextStyle(
            color: Colors.greenAccent.withValues(alpha: 0.4),
            fontSize: 16,
            fontWeight: FontWeight.w700));
  }
}

/// Bottom sheet showing the feature list.
class _FeaturesSheet extends StatelessWidget {
  const _FeaturesSheet();

  @override
  Widget build(BuildContext context) {
    // Twelve feature rows plus a header is taller than a landscape window,
    // so this sheet scrolls too - the same fix as the paywall body
    // (user report 2026-12-11: "bottom overflowed" in landscape).
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          "What's included",
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close,
                            color: Colors.white54, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ..._kFeatures.map(
                    (f) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.check_circle,
                              color: Colors.greenAccent, size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              f,
                              style: const TextStyle(
                                  color: Colors.white70, fontSize: 14),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(
                        backgroundColor: Colors.white10,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 32, vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: const Text(
                        'Got it',
                        style: TextStyle(color: Colors.white, fontSize: 14),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProductTile extends StatelessWidget {
  final ProductDetails product;
  final bool purchasing;
  final String? activeProduct;
  final bool isPlaceholder;
  final VoidCallback onTap;

  const _ProductTile({
    required this.product,
    required this.purchasing,
    required this.activeProduct,
    required this.isPlaceholder,
    required this.onTap,
  });

  String get _label {
    switch (product.id) {
      case 'dp_premium_monthly_2026':
        return 'Monthly';
      case 'dp_premium_yearly_2026':
        return 'Yearly - Best Value';
      case 'dp_premium_lifetime_2026':
        return 'Lifetime - One-time purchase';
      default:
        return product.id;
    }
  }

  String get _priceDisplay {
    final base = product.price;
    if (product.id == 'dp_premium_yearly_2026') return '$base/yr';
    if (product.id == 'dp_premium_lifetime_2026') return base;
    return '$base/mo';
  }

  @override
  Widget build(BuildContext context) {
    final isActive = activeProduct == product.id;
    final disabled = purchasing || isActive || isPlaceholder;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: isPlaceholder ? Colors.white12 : Colors.white10,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: disabled ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_label,
                          style: TextStyle(
                              color: isPlaceholder
                                  ? Colors.white38
                                  : Colors.white,
                              fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text(
                        _priceDisplay,
                        style: TextStyle(
                            color: isPlaceholder
                                ? Colors.white38
                                : Colors.white54,
                            fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (isActive)
                  const Text('Active',
                      style: TextStyle(
                          color: Colors.greenAccent,
                          fontSize: 13,
                          fontWeight: FontWeight.w600))
                else if (isPlaceholder)
                  const Text('Soon',
                      style: TextStyle(color: Colors.white24, fontSize: 13))
                else if (purchasing)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white54),
                  )
                else
                  const Icon(Icons.chevron_right, color: Colors.white38),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
