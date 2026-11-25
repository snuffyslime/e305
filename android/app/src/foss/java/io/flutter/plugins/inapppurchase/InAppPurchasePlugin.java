package io.flutter.plugins.inapppurchase;

import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

/**
 * Pure FOSS no-op stub for `in_app_purchase_android` in the `foss` Android
 * flavor so `GeneratedPluginRegistrant` compiles cleanly without linking
 * proprietary Google Play Billing (`com.android.billingclient`).
 */
public final class InAppPurchasePlugin implements FlutterPlugin {
    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        // Intentionally disabled in FOSS builds (monetization & Play Billing are off).
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        // No-op.
    }
}
