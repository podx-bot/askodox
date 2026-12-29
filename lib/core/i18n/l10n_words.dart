// Made by tool/app_words.py from app_en.arb: do not edit by hand.

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../l10n_generated/app_localizations.dart';
import '../../l10n_generated/app_localizations_en.dart';
import 'app_words.dart';

/// The words of app_en.arb in the screen language (app_words.dart), for every language but Telugu.
class AskodoxL10nWords extends AppLocalizationsEn {
  @override
  String get greeting => askodoxWordsFor('Good morning');
  @override
  String get discover => askodoxWordsFor('Discover near you');
  @override
  String get searchHint => askodoxWordsFor('Search products, shops and sellers');
  @override
  String get categories => askodoxWordsFor('Categories');
  @override
  String get seeAll => askodoxWordsFor('See all');
  @override
  String get featured => askodoxWordsFor('Featured near you');
  @override
  String get home => askodoxWordsFor('Home');
  @override
  String get search => askodoxWordsFor('Search');
  @override
  String get watchlist => askodoxWordsFor('Watchlist');
  @override
  String get profile => askodoxWordsFor('Profile');
  @override
  String get notifications => askodoxWordsFor('Notifications');
  @override
  String get retry => askodoxWordsFor('Retry');
  @override
  String get sellerDashboard => askodoxWordsFor('Seller dashboard');
  @override
  String get sellerProducts => askodoxWordsFor('Products');
  @override
  String get sellerRequests => askodoxWordsFor('Requests');
  @override
  String get sellerInsights => askodoxWordsFor('Insights');
  @override
  String get sellerProfile => askodoxWordsFor('Seller profile');
  @override
  String get inStock => askodoxWordsFor('In stock');
  @override
  String get lowStock => askodoxWordsFor('Low stock');
  @override
  String get outOfStock => askodoxWordsFor('Out of stock');
  @override
  String get verificationPending => askodoxWordsFor('Verification pending');
  @override
  String get adminDashboard => askodoxWordsFor('Admin dashboard');
  @override
  String get sellerVerification => askodoxWordsFor('Seller verification');
  @override
  String get productRequests => askodoxWordsFor('Product requests');
  @override
  String get moderation => askodoxWordsFor('Moderation');
  @override
  String get support => askodoxWordsFor('Support');
  @override
  String get auditLog => askodoxWordsFor('Audit log');
  @override
  String get billing => askodoxWordsFor('Billing');
  @override
  String get sellerPlans => askodoxWordsFor('Seller plans');
  @override
  String get comparePlans => askodoxWordsFor('Compare plans');
  @override
  String get demoPricing => askodoxWordsFor('Demo pricing only');
  @override
  String get noRealBilling => askodoxWordsFor('Demo data on this phone only. No real billing or buyer charges.');
  @override
  String get monthly => askodoxWordsFor('Monthly');
  @override
  String get annual => askodoxWordsFor('Annual');
  @override
  String get currentPlan => askodoxWordsFor('Current plan');
  @override
  String get month => askodoxWordsFor('month');
  @override
  String get year => askodoxWordsFor('year');
  @override
  String saveAmount(Object amount) => askodoxFill('Save {0}', [amount]);
  @override
  String productLimit(Object count) => askodoxFill('{0} active product listings', [count]);
  @override
  String get shopVisibility => askodoxWordsFor('Shop visibility');
  @override
  String get upgradePlan => askodoxWordsFor('Upgrade plan');
  @override
  String get downgrade => askodoxWordsFor('Downgrade');
  @override
  String get reactivate => askodoxWordsFor('Reactivate');
  @override
  String get cancelPlan => askodoxWordsFor('Cancel plan');
  @override
  String startFreeTrial(Object days) => askodoxFill('Start {0}-day free trial', [days]);
  @override
  String get feature => askodoxWordsFor('Feature');
  @override
  String get productListings => askodoxWordsFor('Product listing limit');
  @override
  String get buyerRequestAccess => askodoxWordsFor('Buyer request access');
  @override
  String get demandAnalytics => askodoxWordsFor('Demand analytics');
  @override
  String get days => askodoxWordsFor('days');
  @override
  String get priceAlerts => askodoxWordsFor('Price alerts');
  @override
  String get basic => askodoxWordsFor('Basic');
  @override
  String get included => askodoxWordsFor('Included');
  @override
  String get promotionalOffers => askodoxWordsFor('Promotional offers');
  @override
  String get featuredPlacement => askodoxWordsFor('Featured placement');
  @override
  String get supportLevel => askodoxWordsFor('Support level');
  @override
  String get multiShop => askodoxWordsFor('Multi-shop access (sample only)');
  @override
  String get sellerUsage => askodoxWordsFor('Seller usage');
  @override
  String get activeListings => askodoxWordsFor('Active product listings used');
  @override
  String get offers => askodoxWordsFor('Offers used');
  @override
  String get requestResponses => askodoxWordsFor('Buyer request responses used');
  @override
  String get shopCount => askodoxWordsFor('Shop count');
  @override
  String get analyticsAccess => askodoxWordsFor('Analytics access level');
  @override
  String historyDays(Object days) => askodoxFill('{0}-day history', [days]);
  @override
  String get storageUsage => askodoxWordsFor('Storage usage');
  @override
  String get placeholder => askodoxWordsFor('Sample only');
  @override
  String get limitReached => askodoxWordsFor('Plan limit reached');
  @override
  String limitExplanation(Object used, Object limit) => askodoxFill('You are using {0} of {1}. Upgrade to continue your work without a stop.', [used, limit]);
  @override
  String get currentSubscription => askodoxWordsFor('Current subscription');
  @override
  String get billingCycle => askodoxWordsFor('Billing cycle');
  @override
  String get subscriptionStatus => askodoxWordsFor('Subscription status');
  @override
  String get startDate => askodoxWordsFor('Start date');
  @override
  String get renewalDate => askodoxWordsFor('Renewal date');
  @override
  String get trialStatus => askodoxWordsFor('Trial status');
  @override
  String get autoRenew => askodoxWordsFor('Auto-renew status');
  @override
  String get paymentMethod => askodoxWordsFor('Payment method (sample only)');
  @override
  String get downgradeScheduled => askodoxWordsFor('Downgrade scheduled');
  @override
  String get nextRenewal => askodoxWordsFor('Starts at the next renewal');
  @override
  String get invoiceHistory => askodoxWordsFor('Invoice history');
  @override
  String get restorePurchase => askodoxWordsFor('Restore purchase (sample only)');
  @override
  String get planUnavailable => askodoxWordsFor('Plan unavailable');
  @override
  String get reviewOrder => askodoxWordsFor('Review demo order');
  @override
  String get promoCode => askodoxWordsFor('Promo code');
  @override
  String get promoApplied => askodoxWordsFor('Demo promo applied');
  @override
  String get promoInvalid => askodoxWordsFor('Promo code invalid, expired, or usage limit reached');
  @override
  String get continueToDemoPayment => askodoxWordsFor('Continue to demo payment');
  @override
  String get demoPayment => askodoxWordsFor('Demo payment');
  @override
  String get demoPaymentOnly => askodoxWordsFor('Demo payment only');
  @override
  String get noPaymentDetails => askodoxWordsFor('Do not enter real card, UPI, wallet, or bank details.');
  @override
  String get upi => askodoxWordsFor('UPI (sample)');
  @override
  String get card => askodoxWordsFor('Credit or debit card placeholder');
  @override
  String get netBanking => askodoxWordsFor('Net banking (sample only)');
  @override
  String get wallet => askodoxWordsFor('Wallet (sample)');
  @override
  String get confirmDemoPayment => askodoxWordsFor('Confirm mock payment');
  @override
  String get simulateFailure => askodoxWordsFor('Test a failed payment');
  @override
  String get paymentSuccessful => askodoxWordsFor('Demo payment successful');
  @override
  String get entitlementsRefreshed => askodoxWordsFor('Your subscription is on and your plan features are updated. The final confirmation must come from our server.');
  @override
  String get done => askodoxWordsFor('Done');
  @override
  String get paymentFailed => askodoxWordsFor('Payment failed');
  @override
  String get paymentFailureHelp => askodoxWordsFor('Retry, change the demo method, contact support, or continue on the free plan.');
  @override
  String get retryPayment => askodoxWordsFor('Retry payment');
  @override
  String get continueFree => askodoxWordsFor('Continue on free plan');
  @override
  String get noInvoices => askodoxWordsFor('No invoices');
  @override
  String get gstPlaceholder => askodoxWordsFor('GST fields are placeholders');
  @override
  String get notTaxCompliant => askodoxWordsFor('Demo invoice only. GST calculations are not tax compliant.');
  @override
  String get taxPlaceholder => askodoxWordsFor('Tax (sample)');
  @override
  String get downloadPlaceholder => askodoxWordsFor('Download invoice placeholder');
  @override
  String get subscriptionManagement => askodoxWordsFor('Subscription management');
  @override
  String get mrr => askodoxWordsFor('Monthly recurring revenue');
  @override
  String get arr => askodoxWordsFor('Annual recurring revenue');
  @override
  String get activePaidSellers => askodoxWordsFor('Active paid sellers');
  @override
  String get trialSellers => askodoxWordsFor('Trial sellers');
  @override
  String get conversionRate => askodoxWordsFor('Conversion rate');
  @override
  String get failedPayments => askodoxWordsFor('Failed payments');
  @override
  String get cancelledSubscriptions => askodoxWordsFor('Cancelled subscriptions');
  @override
  String get demoRevenueData => askodoxWordsFor('Demo revenue data');
  @override
  String get revenueByPlan => askodoxWordsFor('Revenue by plan');
  @override
  String get revenueTrend => askodoxWordsFor('Revenue trend (demo)');
  @override
  String get filterStatus => askodoxWordsFor('Filter by subscription status');
  @override
  String get allStatuses => askodoxWordsFor('All statuses');
  @override
  String get paymentStatus => askodoxWordsFor('Payment status');
  @override
  String get noPaymentAttempt => askodoxWordsFor('No payment attempt');
  @override
  String get changePlan => askodoxWordsFor('Change plan');
  @override
  String get grantTrial => askodoxWordsFor('Grant trial');
  @override
  String get extendTrial => askodoxWordsFor('Extend trial');
  @override
  String get manualDiscount => askodoxWordsFor('Apply manual discount');
  @override
  String get markPaymentReceived => askodoxWordsFor('Mark payment received (sample only)');
  @override
  String get mockRefund => askodoxWordsFor('Demo refund action');
  @override
  String get paymentFailures => askodoxWordsFor('Payment failures');
  @override
  String get noPaymentFailures => askodoxWordsFor('No failed payments');
  @override
  String get trialUnavailable => askodoxWordsFor('Trial is unavailable');
  @override
  String get demoActionRecorded => askodoxWordsFor('Demo admin action recorded');
  @override
  String get adminReasonRequired => askodoxWordsFor('Reason needed (admin)');
  @override
  String get adminReason => askodoxWordsFor('Internal reason');
  @override
  String get cancel => askodoxWordsFor('Cancel');
  @override
  String get confirm => askodoxWordsFor('Confirm');
  @override
  String get communicationCenter => askodoxWordsFor('Communication center');
  @override
  String get productRequestsNew => askodoxWordsFor('Product requests');
  @override
  String get followedShops => askodoxWordsFor('Followed shops');
  @override
  String get notificationPreferencesNew => askodoxWordsFor('Notification preferences');
  @override
  String get markAllRead => askodoxWordsFor('Mark all read');
  @override
  String get archive => askodoxWordsFor('Archive');
  @override
  String get delete => askodoxWordsFor('Delete');
  @override
  String get requestProduct => askodoxWordsFor('Request product');
  @override
  String get customerEngagement => askodoxWordsFor('Customer engagement');
  @override
  String get campaigns => askodoxWordsFor('Campaigns');
  @override
  String get followers => askodoxWordsFor('Followers');
  @override
  String get announcements => askodoxWordsFor('Announcements');
  @override
  String get smartSearch => askodoxWordsFor('Smart search');
  @override
  String get barcodeSearch => askodoxWordsFor('Barcode search');
  @override
  String get ocrProductMatching => askodoxWordsFor('Matching products by reading photos');
  @override
  String get imageSearch => askodoxWordsFor('Image search');
  @override
  String get voiceSearch => askodoxWordsFor('Voice search');
  @override
  String get mockDataOnly => askodoxWordsFor('Demo only • local data • no external APIs');
  @override
  String get analyticsToday => askodoxWordsFor('Today');
  @override
  String get analytics7Days => askodoxWordsFor('Last 7 days');
  @override
  String get analytics30Days => askodoxWordsFor('Last 30 days');
  @override
  String get analytics90Days => askodoxWordsFor('Last 90 days');
  @override
  String get analyticsCustom => askodoxWordsFor('Custom range');
  @override
  String get buyerInsights => askodoxWordsFor('Buyer insights');
  @override
  String get sellerAnalytics => askodoxWordsFor('Seller analytics');
  @override
  String get privacySafeDemo => askodoxWordsFor('Private demo data on this phone. Your own activity is never shown to sellers.');
  @override
  String get activitySummary => askodoxWordsFor('This week was the busiest; you can read the summary without the chart.');
  @override
  String get aggregatedDemoData => askodoxWordsFor('Only total demo numbers · no information about any one buyer');
  @override
  String get engagementTrendSummary => askodoxWordsFor('Engagement is increasing compared with the previous period.');
  @override
  String get productPerformance => askodoxWordsFor('Product performance');
  @override
  String get sortBy => askodoxWordsFor('Sort by');
  @override
  String get noProductPerformance => askodoxWordsFor('No product performance data');
  @override
  String get marketAnalytics => askodoxWordsFor('Market analytics');
  @override
  String get priceCompetitiveness => askodoxWordsFor('Price competitiveness');
  @override
  String get areaAnalytics => askodoxWordsFor('Area analytics');
  @override
  String get campaignAnalytics => askodoxWordsFor('Campaign analytics');
  @override
  String get businessIntelligence => askodoxWordsFor('Analytics and business intelligence');
  @override
  String get overview => askodoxWordsFor('Overview');
  @override
  String get funnels => askodoxWordsFor('Funnels');
  @override
  String get retention => askodoxWordsFor('Retention');
  @override
  String get searchIntelligence => askodoxWordsFor('Search intelligence');
  @override
  String get dataQuality => askodoxWordsFor('Data quality');
  @override
  String get reportBuilder => askodoxWordsFor('Report builder');
  @override
  String get analyticsPrivacy => askodoxWordsFor('Analytics privacy');
  @override
  String get analyticsPrivacyExplanation => askodoxWordsFor('Analytics stays on this device, uses only total demo numbers, and never records phone numbers, addresses, OTPs, tokens, documents, identities, or exact locations.');
  @override
  String get basicUsageAnalytics => askodoxWordsFor('Allow basic usage analytics');
  @override
  String get basicUsageExplanation => askodoxWordsFor('Records only general types of use, without private details, to improve the demo.');
  @override
  String get recommendationAnalytics => askodoxWordsFor('Allow product recommendation analytics');
  @override
  String get businessPerformanceAnalytics => askodoxWordsFor('Allow business performance analytics');
  @override
  String get marketComparisonAnalytics => askodoxWordsFor('Allow comparing with the market (totals only)');
  @override
  String get collectedCategories => askodoxWordsFor('View the kinds of activity we collect');
  @override
  String get clearLocalAnalytics => askodoxWordsFor('Clear local analytics history');
  @override
  String get localAnalyticsCleared => askodoxWordsFor('Usage history on this phone cleared.');
  @override
  String get offlineCopy => askodoxWordsFor('Offline copy');
  @override
  String get connectionLimited => askodoxWordsFor('Connection is limited');
  @override
  String get syncStatus => askodoxWordsFor('Sync status');
  @override
  String get dismiss => askodoxWordsFor('Dismiss');
  @override
  String get cachedProducts => askodoxWordsFor('Cached products');
  @override
  String get cachedShopData => askodoxWordsFor('Cached shop data');
  @override
  String get searchHistorySize => askodoxWordsFor('Search history size');
  @override
  String get imageCacheSize => askodoxWordsFor('Image cache size');
  @override
  String get analyticsCacheSize => askodoxWordsFor('Analytics cache size');
  @override
  String get pendingSyncSize => askodoxWordsFor('Pending sync size');
  @override
  String get totalLocalStorage => askodoxWordsFor('Total local storage used');
  @override
  String get clearSearchHistory => askodoxWordsFor('Clear search history');
  @override
  String get clearStaleData => askodoxWordsFor('Clear old data');
  @override
  String get clearAnalyticsCache => askodoxWordsFor('Clear analytics cache');
  @override
  String get clearAllLocalData => askodoxWordsFor('Clear all local data');
  @override
  String get clearLocalDataConfirmation => askodoxWordsFor('Clear saved copies and waiting changes? Your sign-in and settings are kept.');
  @override
  String get clear => askodoxWordsFor('Clear');
  @override
  String get developerToolsUnavailable => askodoxWordsFor('Developer tools are unavailable in production.');
  @override
  String get performanceMonitor => askodoxWordsFor('Performance monitor');
  @override
  String get cacheHits => askodoxWordsFor('Cache hits');
  @override
  String get cacheMisses => askodoxWordsFor('Cache misses');
  @override
  String get memoryUsagePlaceholder => askodoxWordsFor('Memory usage (sample only)');
  @override
  String get pendingChanges => askodoxWordsFor('Pending changes');
  @override
  String get failedChanges => askodoxWordsFor('Failed changes');
  @override
  String get connectionState => askodoxWordsFor('Connection state');
  @override
  String get lastSuccessfulSync => askodoxWordsFor('Last successful sync');
  @override
  String get never => askodoxWordsFor('Never');
  @override
  String get syncNow => askodoxWordsFor('Sync now');
  @override
  String get clearCompletedHistory => askodoxWordsFor('Clear completed history');
  @override
  String get noPendingChanges => askodoxWordsFor('No pending changes');
  @override
  String get viewConflict => askodoxWordsFor('View what does not match');
  @override
  String get remove => askodoxWordsFor('Remove');
  @override
  String get resolveConflict => askodoxWordsFor('Resolve conflict');
  @override
  String get priceConflictExample => askodoxWordsFor('Price changed on this phone and on the server');
  @override
  String get localValue => askodoxWordsFor('Value on this phone');
  @override
  String get remoteValue => askodoxWordsFor('Value on the server');
  @override
  String get recommendedAction => askodoxWordsFor('Recommended action');
  @override
  String get keepLatestValue => askodoxWordsFor('Use the latest timestamp');
  @override
  String get resolution => askodoxWordsFor('Resolution');
  @override
  String get applyResolution => askodoxWordsFor('Use this solution');
  @override
  String get privacyCenter => askodoxWordsFor('Privacy center');
  @override
  String get privacyIntro => askodoxWordsFor('Control how ASKODOX uses local mock data. Production practices require privacy and legal review.');
  @override
  String get privacyDataCollected => askodoxWordsFor('Data collected');
  @override
  String get privacyDataCollectedBody => askodoxWordsFor('Profile, consent, saved items and activity needed for features.');
  @override
  String get privacySharing => askodoxWordsFor('Data sharing');
  @override
  String get privacySharingBody => askodoxWordsFor('Sellers receive only request details and a rough total of demand—not buyer contact details.');
  @override
  String get privacyLocation => askodoxWordsFor('Location usage');
  @override
  String get privacyLocationBody => askodoxWordsFor('Your location is used to find nearby shops. You can clear saved locations or turn off the history at any time.');
  @override
  String get privacyAnalytics => askodoxWordsFor('Analytics usage');
  @override
  String get privacyAnalyticsBody => askodoxWordsFor('Sharing usage data is optional. It is off until you turn it on, and you can turn it off again.');
  @override
  String get privacySellerVisibility => askodoxWordsFor('Seller visibility');
  @override
  String get privacySellerVisibilityBody => askodoxWordsFor('Sellers never receive your phone number, exact home address, saved locations, private history or device ID.');
  @override
  String get privacyRetention => askodoxWordsFor('How long data is kept');
  @override
  String get privacyRetentionBody => askodoxWordsFor('Demo data on this phone can be cleared. Rules for how long real data is kept still need approval.');
  @override
  String get consentHistory => askodoxWordsFor('Consent history');
  @override
  String get consentHistoryEmpty => askodoxWordsFor('No consent changes recorded on this device.');
  @override
  String get requestDataDownload => askodoxWordsFor('Request data download');
  @override
  String get placeholderOnly => askodoxWordsFor('Sample only—no request leaves this device.');
  @override
  String get deleteAccount => askodoxWordsFor('Delete account');
  @override
  String get accountDeletionWarning => askodoxWordsFor('This is a demo. In real use, some data may be kept to follow the law or to prevent fraud.');
  @override
  String get priceBenchmarkTitle => askodoxWordsFor('Local vs online price benchmark');
  @override
  String get localPriceSummary => askodoxWordsFor('Local price summary');
  @override
  String get onlinePriceSummary => askodoxWordsFor('Online price summary');
  @override
  String get lowestPrice => askodoxWordsFor('Lowest');
  @override
  String get averagePrice => askodoxWordsFor('Average');
  @override
  String get highestPrice => askodoxWordsFor('Highest');
  @override
  String get nearbyShops => askodoxWordsFor('Nearby shops');
  @override
  String get nearestShop => askodoxWordsFor('Nearest shop');
  @override
  String get updatedToday => askodoxWordsFor('Updated today');
  @override
  String get lowestEffectivePrice => askodoxWordsFor('Lowest effective price');
  @override
  String get sourcesCompared => askodoxWordsFor('Sources compared');
  @override
  String get deliveryAndFeesIncluded => askodoxWordsFor('Demo delivery and platform fees included');
  @override
  String get comparisonUnavailable => askodoxWordsFor('Price comparison is temporarily unavailable. Try again.');
  @override
  String get insufficientObservations => askodoxWordsFor('Not enough data');
  @override
  String get potentialSavings => askodoxWordsFor('Potential savings');
  @override
  String get potentialSavingsDisclaimer => askodoxWordsFor('Potential savings based on recently available prices.');
  @override
  String get confidence => askodoxWordsFor('Confidence');
  @override
  String get priceStandard => askodoxWordsFor('Usual price and fair range');
  @override
  String get observedAverage => askodoxWordsFor('Overall observed average');
  @override
  String get medianPrice => askodoxWordsFor('Median price');
  @override
  String get observations => askodoxWordsFor('Observations');
  @override
  String get fairPriceRange => askodoxWordsFor('Fair price range');
  @override
  String get volatility => askodoxWordsFor('Price ups and downs');
  @override
  String get onlineSources => askodoxWordsFor('Demo online price sources');
  @override
  String get onlineSourceUnavailable => askodoxWordsFor('Online source unavailable');
  @override
  String get minimumOrder => askodoxWordsFor('Minimum order');
  @override
  String get mockPriceHistory => askodoxWordsFor('Demo price history');
  @override
  String get mockHistoryDisclosure => askodoxWordsFor('Demonstration data only; this is not real price history.');
  @override
  String get priceComparisonDisclosure => askodoxWordsFor('Prices, stock and fees may change. ASKODOX helps users compare recently available information but does not guarantee the final selling price. Confirm the price directly with the seller or online provider before purchase.');
  @override
  String localCheaperInsight(Object amount) => askodoxFill('Lowest local price is {0} lower than the effective online price.', [amount]);
  @override
  String onlineCheaperInsight(Object amount) => askodoxFill('Online effective price is currently {0} lower.', [amount]);
  @override
  String get pricesSimilar => askodoxWordsFor('Local and online prices are nearly the same.');
  @override
  String get stalePriceWarning => askodoxWordsFor('Price comparison may be outdated. Confirm the final price before purchase.');
  @override
  String get noOnlinePrice => askodoxWordsFor('No online price available');
  @override
  String get noLocalSeller => askodoxWordsFor('No local seller available');
  @override
  String get productMatchFailed => askodoxWordsFor('Product match failed. Compare pack sizes carefully.');
  @override
  String get confidenceHigh => askodoxWordsFor('High');
  @override
  String get confidenceMedium => askodoxWordsFor('Medium');
  @override
  String get confidenceLow => askodoxWordsFor('Low');
}

class AskodoxL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  const AskodoxL10nDelegate();

  @override
  bool isSupported(Locale locale) => AppLocalizations.delegate.isSupported(locale);

  @override
  Future<AppLocalizations> load(Locale locale) => locale.languageCode == 'te'
      ? AppLocalizations.delegate.load(locale)
      : SynchronousFuture<AppLocalizations>(AskodoxL10nWords());

  @override
  bool shouldReload(AskodoxL10nDelegate old) => false;
}
