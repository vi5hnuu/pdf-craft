package com.vi5hnu.pdf_craft

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.QueryProductDetailsParams
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Read-only view of the discount offers configured in Play Console on one-time products.
 *
 * in_app_purchase exposes only a product's final price to Dart, with no offer token, full price,
 * discount or end date, so the app could neither show "40% off, ends in 2d" nor buy a specific
 * offer. This channel reads those fields straight from the Billing Library already bundled by
 * the plugin. Buying still goes through the plugin (with the token from here), so purchases keep
 * arriving on its purchase stream.
 *
 * Each query opens its own short-lived connection and closes it; it never handles purchases.
 */
class PlayOffersChannel(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method != "queryOffers") return@setMethodCallHandler result.notImplemented()
            val ids = call.argument<List<String>>("productIds").orEmpty()
            if (ids.isEmpty()) return@setMethodCallHandler result.success(emptyList<Any>())
            query(ids) { offers -> main.post { result.success(offers) } }
        }
    }

    private fun query(ids: List<String>, done: (List<Map<String, Any?>>) -> Unit) {
        val client = BillingClient.newBuilder(context)
            // The builder refuses to build without this; nothing is ever purchased on this client.
            .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
            .setListener { _, _ -> }
            .build()
        var finished = false
        fun finish(offers: List<Map<String, Any?>>) {
            if (finished) return
            finished = true
            client.endConnection()
            done(offers)
        }
        client.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(setup: BillingResult) {
                if (setup.responseCode != BillingClient.BillingResponseCode.OK) {
                    return finish(emptyList())
                }
                val params = QueryProductDetailsParams.newBuilder()
                    .setProductList(ids.map {
                        QueryProductDetailsParams.Product.newBuilder()
                            .setProductId(it)
                            .setProductType(BillingClient.ProductType.INAPP)
                            .build()
                    })
                    .build()
                client.queryProductDetailsAsync(params) { res, details ->
                    if (res.responseCode != BillingClient.BillingResponseCode.OK) {
                        return@queryProductDetailsAsync finish(emptyList())
                    }
                    finish(details.productDetailsList.flatMap(::offersOf))
                }
            }

            override fun onBillingServiceDisconnected() = finish(emptyList())
        })
    }

    private fun offersOf(product: ProductDetails): List<Map<String, Any?>> =
        product.oneTimePurchaseOfferDetailsList.orEmpty().mapNotNull { offer ->
            try {
                mapOf(
                    "productId" to product.productId,
                    "offerId" to offer.offerId,
                    "offerToken" to offer.offerToken,
                    "offerTags" to offer.offerTags,
                    "formattedPrice" to offer.formattedPrice,
                    "priceMicros" to offer.priceAmountMicros,
                    "currency" to offer.priceCurrencyCode,
                    "fullPriceMicros" to offer.fullPriceMicros,
                    "percentDiscount" to offer.discountDisplayInfo?.percentageDiscount,
                    "startMillis" to offer.validTimeWindow?.startTimeMillis,
                    "endMillis" to offer.validTimeWindow?.endTimeMillis,
                )
            } catch (e: Exception) {
                Log.w("PdfCraft", "Skipping unreadable offer on ${product.productId}", e)
                null
            }
        }

    companion object {
        const val CHANNEL = "com.vi5hnu.pdf_craft/play_offers"
    }
}
