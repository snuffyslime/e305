import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import 'supporter_models.dart';

/// Outcome of a platform-store donation purchase or restoration attempt.
enum StorePurchaseStatus {
  purchased,
  restored,
  cancelled,
  unavailable,
  error,
}

/// Result returned by [StoreBillingAdapter].
class StorePurchaseResult {
  const StorePurchaseResult({
    required this.status,
    this.source,
    this.message,
  });

  final StorePurchaseStatus status;

  /// Canonical supporter source identifier (`play_store`, `app_store`, `mac_app_store`).
  final String? source;
  final String? message;

  bool get unlocksSupporter =>
      status == StorePurchaseStatus.purchased ||
      status == StorePurchaseStatus.restored;
}

/// Platform billing abstraction for Google Play Billing (Android) and Apple
/// StoreKit (iOS & Mac App Store on macOS).
abstract class StoreBillingAdapter {
  /// Friendly store name for the active platform, or `null` when this platform
  /// has no integrated app store billing (e.g. Linux / Windows / Web).
  String? get storeDisplayName;

  /// Canonical source ID recorded when a purchase succeeds.
  String? get storeSourceId;

  /// Loads localized price strings (`productId -> localizedPrice`) from the
  /// platform store when available. Returns an empty map if unavailable.
  Future<Map<String, String>> loadLocalizedPrices() async => const {};

  /// Launches a native store purchase sheet for [tier].
  Future<StorePurchaseResult> purchase(DonationTier tier);

  /// Queries the platform store for any prior supporter pass or subscription.
  Future<StorePurchaseResult> restorePurchases();
}

/// Thin testable wrapper over [InAppPurchase.instance] so billing logic can be
/// verified deterministically in unit and widget tests without a live store.
abstract class InAppPurchaseGateway {
  Stream<List<PurchaseDetails>> get purchaseStream;
  Future<bool> isAvailable();
  Future<ProductDetailsResponse> queryProductDetails(Set<String> identifiers);
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  });
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam});
  Future<void> completePurchase(PurchaseDetails purchase);
  Future<void> restorePurchases();
}

class _DefaultInAppPurchaseGateway implements InAppPurchaseGateway {
  _DefaultInAppPurchaseGateway();

  InAppPurchase get _iap => InAppPurchase.instance;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _iap.purchaseStream;

  @override
  Future<bool> isAvailable() => _iap.isAvailable();

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> identifiers) =>
      _iap.queryProductDetails(identifiers);

  @override
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  }) => _iap.buyConsumable(
    purchaseParam: purchaseParam,
    autoConsume: autoConsume,
  );

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) =>
      _iap.buyNonConsumable(purchaseParam: purchaseParam);

  @override
  Future<void> completePurchase(PurchaseDetails purchase) =>
      _iap.completePurchase(purchase);

  @override
  Future<void> restorePurchases() => _iap.restorePurchases();
}

/// Native [StoreBillingAdapter] powered by Flutter's official `in_app_purchase`
/// plugin (Google Play Billing on Android; Apple StoreKit on iOS & macOS).
class InAppPurchaseStoreBillingAdapter implements StoreBillingAdapter {
  InAppPurchaseStoreBillingAdapter({
    InAppPurchaseGateway? gateway,
    this.platformOverride,
    this.purchaseTimeout = const Duration(minutes: 3),
    this.restoreWaitWindow = const Duration(seconds: 3),
  }) : _gateway = gateway ?? _DefaultInAppPurchaseGateway();

  /// Shared app-wide singleton initialized at startup in `main.dart` so
  /// pending or Store-promoted transactions are always observed and completed.
  static final InAppPurchaseStoreBillingAdapter instance =
      InAppPurchaseStoreBillingAdapter();

  final InAppPurchaseGateway _gateway;
  final TargetPlatform? platformOverride;
  final Duration purchaseTimeout;
  final Duration restoreWaitWindow;

  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;
  void Function(String source)? _onEntitlementUnlocked;
  final Map<String, ProductDetails> _productCache = {};

  String? _pendingProductId;
  Completer<StorePurchaseResult>? _pendingPurchaseCompleter;

  Completer<StorePurchaseResult>? _pendingRestoreCompleter;
  Timer? _restoreTimer;
  bool _restoredAnySupporterProduct = false;

  TargetPlatform get _platform => platformOverride ?? defaultTargetPlatform;

  bool get _isSupportedPlatform => !kIsWeb && _platform == TargetPlatform.android;

  @override
  String? get storeDisplayName {
    if (kIsWeb) return null;
    return switch (_platform) {
      TargetPlatform.android => 'Google Play Store',
      _ => null,
    };
  }

  @override
  String? get storeSourceId {
    if (kIsWeb) return null;
    return switch (_platform) {
      TargetPlatform.android => 'play_store',
      _ => null,
    };
  }

  /// Begins listening to the platform store's `purchaseStream`. Safe to call
  /// multiple times; updates [onEntitlementUnlocked] if provided.
  void initialize({void Function(String source)? onEntitlementUnlocked}) {
    if (onEntitlementUnlocked != null) {
      _onEntitlementUnlocked = onEntitlementUnlocked;
    }
    if (!_isSupportedPlatform || _purchaseSub != null) return;
    try {
      _purchaseSub = _gateway.purchaseStream.listen(
        _handlePurchaseUpdates,
        onError: (Object error) {
          _completePendingPurchase(
            StorePurchaseResult(
              status: StorePurchaseStatus.error,
              message: 'Store billing error: $error',
            ),
          );
        },
      );
    } on MissingPluginException {
      // Running in a test or desktop environment without native store channels.
    } catch (_) {
      // Non-fatal; purchase() will report unavailability gracefully.
    }
  }

  Future<void> dispose() async {
    _restoreTimer?.cancel();
    _restoreTimer = null;
    await _purchaseSub?.cancel();
    _purchaseSub = null;
  }

  @override
  Future<Map<String, String>> loadLocalizedPrices() async {
    if (!_isSupportedPlatform) return const {};
    initialize();
    try {
      final available = await _gateway.isAvailable();
      if (!available) return const {};
      final response = await _gateway.queryProductDetails(
        DonationTiers.allProductIds,
      );
      for (final product in response.productDetails) {
        _productCache[product.id] = product;
      }
      return {
        for (final entry in _productCache.entries) entry.key: entry.value.price,
      };
    } on MissingPluginException {
      return const {};
    } on PlatformException {
      return const {};
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<StorePurchaseResult> purchase(DonationTier tier) async {
    final storeName = storeDisplayName;
    if (!_isSupportedPlatform || storeName == null) {
      return const StorePurchaseResult(
        status: StorePurchaseStatus.unavailable,
        message: 'Store billing is only available on Android, iOS, and macOS.',
      );
    }

    initialize();

    try {
      final available = await _gateway.isAvailable();
      if (!available) {
        return StorePurchaseResult(
          status: StorePurchaseStatus.unavailable,
          message:
              '$storeName billing is currently unavailable on this device.',
        );
      }

      var product = _productCache[tier.productId];
      if (product == null) {
        final response = await _gateway.queryProductDetails({tier.productId});
        for (final detail in response.productDetails) {
          _productCache[detail.id] = detail;
        }
        product = _productCache[tier.productId];
      }

      if (product == null) {
        return StorePurchaseResult(
          status: StorePurchaseStatus.unavailable,
          message:
              '$storeName product "${tier.productId}" is not live yet. It will activate automatically once configured in $storeName.',
        );
      }

      final completer = Completer<StorePurchaseResult>();
      _pendingProductId = tier.productId;
      _pendingPurchaseCompleter = completer;

      final param = PurchaseParam(productDetails: product);
      final initiated = tier.isConsumable
          ? await _gateway.buyConsumable(
              purchaseParam: param,
              autoConsume: true,
            )
          : await _gateway.buyNonConsumable(purchaseParam: param);

      if (!initiated) {
        _clearPendingPurchase();
        return StorePurchaseResult(
          status: StorePurchaseStatus.error,
          message: 'Could not open the $storeName purchase sheet.',
        );
      }

      return await completer.future.timeout(
        purchaseTimeout,
        onTimeout: () {
          _clearPendingPurchase();
          return StorePurchaseResult(
            status: StorePurchaseStatus.cancelled,
            message: 'Purchase is still pending in $storeName.',
          );
        },
      );
    } on MissingPluginException {
      _clearPendingPurchase();
      return StorePurchaseResult(
        status: StorePurchaseStatus.unavailable,
        message:
            '$storeName in-app purchases activate on published $storeName builds.',
      );
    } on PlatformException catch (error) {
      _clearPendingPurchase();
      return StorePurchaseResult(
        status: StorePurchaseStatus.error,
        message: error.message ?? 'Could not complete $storeName purchase.',
      );
    } catch (error) {
      _clearPendingPurchase();
      return StorePurchaseResult(
        status: StorePurchaseStatus.error,
        message: 'Could not complete $storeName purchase: $error',
      );
    }
  }

  @override
  Future<StorePurchaseResult> restorePurchases() async {
    final storeName = storeDisplayName;
    if (!_isSupportedPlatform || storeName == null) {
      return const StorePurchaseResult(
        status: StorePurchaseStatus.unavailable,
        message:
            'Store purchase restoration is only available on Android, iOS, and macOS.',
      );
    }

    initialize();

    try {
      final available = await _gateway.isAvailable();
      if (!available) {
        return StorePurchaseResult(
          status: StorePurchaseStatus.unavailable,
          message:
              '$storeName billing is currently unavailable on this device.',
        );
      }

      _restoreTimer?.cancel();
      _restoredAnySupporterProduct = false;
      final completer = Completer<StorePurchaseResult>();
      _pendingRestoreCompleter = completer;

      await _gateway.restorePurchases();

      _restoreTimer = Timer(restoreWaitWindow, () {
        if (!completer.isCompleted) {
          completer.complete(
            _restoredAnySupporterProduct
                ? StorePurchaseResult(
                    status: StorePurchaseStatus.restored,
                    source: storeSourceId,
                    message: 'Supporter perks restored from $storeName!',
                  )
                : StorePurchaseResult(
                    status: StorePurchaseStatus.cancelled,
                    message:
                        'No prior restorable $storeName supporter pass or subscription was found.',
                  ),
          );
        }
        _pendingRestoreCompleter = null;
      });

      return await completer.future;
    } on MissingPluginException {
      return StorePurchaseResult(
        status: StorePurchaseStatus.unavailable,
        message:
            '$storeName purchase restoration activates on published $storeName builds.',
      );
    } on PlatformException catch (error) {
      return StorePurchaseResult(
        status: StorePurchaseStatus.error,
        message: error.message ?? 'Could not restore $storeName purchases.',
      );
    } catch (error) {
      return StorePurchaseResult(
        status: StorePurchaseStatus.error,
        message: 'Could not restore $storeName purchases: $error',
      );
    }
  }

  Future<void> _handlePurchaseUpdates(List<PurchaseDetails> updates) async {
    final source = storeSourceId ?? 'store';
    for (final purchase in updates) {
      final isKnownSupporterProduct =
          DonationTiers.byProductId(purchase.productID) != null;

      if (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored) {
        if (isKnownSupporterProduct) {
          _onEntitlementUnlocked?.call(source);
        }

        if (purchase.pendingCompletePurchase) {
          try {
            await _gateway.completePurchase(purchase);
          } catch (_) {
            // StoreKit / Play Billing will re-deliver on next launch if needed.
          }
        }

        if (purchase.status == PurchaseStatus.restored &&
            isKnownSupporterProduct) {
          _restoredAnySupporterProduct = true;
          final restoreCompleter = _pendingRestoreCompleter;
          if (restoreCompleter != null && !restoreCompleter.isCompleted) {
            _restoreTimer?.cancel();
            restoreCompleter.complete(
              StorePurchaseResult(
                status: StorePurchaseStatus.restored,
                source: source,
                message:
                    'Supporter perks restored from ${storeDisplayName ?? 'store'}!',
              ),
            );
            _pendingRestoreCompleter = null;
          }
        }

        if (_pendingProductId == purchase.productID) {
          _completePendingPurchase(
            StorePurchaseResult(
              status: purchase.status == PurchaseStatus.restored
                  ? StorePurchaseStatus.restored
                  : StorePurchaseStatus.purchased,
              source: source,
              message: 'Thank you for supporting e305!',
            ),
          );
        }
      } else if (purchase.status == PurchaseStatus.canceled) {
        if (purchase.pendingCompletePurchase) {
          try {
            await _gateway.completePurchase(purchase);
          } catch (_) {}
        }
        if (_pendingProductId == purchase.productID) {
          _completePendingPurchase(
            const StorePurchaseResult(
              status: StorePurchaseStatus.cancelled,
              message: 'Purchase cancelled.',
            ),
          );
        }
      } else if (purchase.status == PurchaseStatus.error) {
        if (purchase.pendingCompletePurchase) {
          try {
            await _gateway.completePurchase(purchase);
          } catch (_) {}
        }
        if (_pendingProductId == purchase.productID) {
          _completePendingPurchase(
            StorePurchaseResult(
              status: StorePurchaseStatus.error,
              message:
                  purchase.error?.message ??
                  'Could not complete ${storeDisplayName ?? 'store'} purchase.',
            ),
          );
        }
      }
    }
  }

  void _completePendingPurchase(StorePurchaseResult result) {
    final completer = _pendingPurchaseCompleter;
    _clearPendingPurchase();
    if (completer != null && !completer.isCompleted) {
      completer.complete(result);
    }
  }

  void _clearPendingPurchase() {
    _pendingProductId = null;
    _pendingPurchaseCompleter = null;
  }
}

/// Outcome of applying a custom app icon.
class AppIconApplyResult {
  const AppIconApplyResult({
    required this.appliedLauncherIcon,
    required this.message,
  });

  /// Whether the OS home-screen / SpringBoard launcher icon was updated.
  final bool appliedLauncherIcon;
  final String message;
}

/// Platform abstraction for switching the app's launcher icon (Android
/// `activity-alias`, iOS `setAlternateIconName`) plus in-app branding.
abstract class AppIconService {
  Future<AppIconApplyResult> applyIcon(AppIconOption option);
}

/// Default [AppIconService] using MethodChannel `org.snuffyslime.e305/app_icon`.
class MethodChannelAppIconService implements AppIconService {
  MethodChannelAppIconService({
    MethodChannel? channel,
    this.platformOverride,
  }) : _channel = channel ?? const MethodChannel('org.snuffyslime.e305/app_icon');

  final MethodChannel _channel;
  final TargetPlatform? platformOverride;

  TargetPlatform get _platform => platformOverride ?? defaultTargetPlatform;

  @override
  Future<AppIconApplyResult> applyIcon(AppIconOption option) async {
    final info = AppIconOptions.byOption(option);
    if (kIsWeb || _platform != TargetPlatform.android) {
      return AppIconApplyResult(
        appliedLauncherIcon: false,
        message:
            'Applied "${info.name}" in-app logo (OS launcher icon switching is available on Android).',
      );
    }
    try {
      final applied = await _channel.invokeMethod<bool>('setAppIcon', {
        'iconId': info.id,
        'androidAlias': info.androidAliasName,
      });
      if (applied == true) {
        return AppIconApplyResult(
          appliedLauncherIcon: true,
          message: 'App logo changed to "${info.name}".',
        );
      }
      return AppIconApplyResult(
        appliedLauncherIcon: false,
        message: 'Applied "${info.name}" in-app logo.',
      );
    } on MissingPluginException {
      return AppIconApplyResult(
        appliedLauncherIcon: false,
        message: 'Applied "${info.name}" in-app logo.',
      );
    } on PlatformException catch (error) {
      return AppIconApplyResult(
        appliedLauncherIcon: false,
        message:
            error.message ??
            'Applied "${info.name}" in-app logo (could not update launcher icon).',
      );
    }
  }
}
