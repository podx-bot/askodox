import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/file_upload.dart';
import '../../../core/api/api_models.dart';
import '../../../core/providers/backend_providers.dart';
import '../../guide/guide_watch.dart';
import '../../shops/application/shop_place_taker.dart' show askodoxShopPlaceTakerProvider;
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/talk_lines.dart';
import 'kept_lists.dart';
import 'save_once.dart';

export 'kept_lists.dart';
export 'save_once.dart';

typedef AskodoxJson = Map<String, Object?>;

AskodoxJson askodoxPosMap(Object? v) => v is Map ? Map<String, Object?>.from(v) : <String, Object?>{};
List<AskodoxJson> askodoxPosList(Object? v) => v is List ? [for (final e in v) askodoxPosMap(e)] : const [];
int askodoxPosInt(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

/// May this person see that money of the shop's hub answer (`sales`, `split`, `dues`)? What the owner did not allow comes as 0 and is
/// named in `money_hidden` (full audit 2026-12-28): such a number is left out, never shown as "₹0". An older server names nothing.
bool askodoxHubShows(Object? hub, String what) => switch (askodoxPosMap(hub)['money_hidden']) {
      final List<Object?> hidden => !hidden.contains(what),
      _ => true,
    };

class AskodoxPosException implements Exception, AskodoxSaveFailure {
  const AskodoxPosException(this.kind, [this.detail = '', this.code = '', this.extra = const {}]);

  /// sign_in | network | not_found | permission | rejected | conflict | failed
  final String kind;
  final String detail;
  final String code;

  /// The server's extra facts with the refusal (owner 2026-12-11): `left_milli` of a short item, the new `preview`
  /// of a changed cart.
  final AskodoxJson extra;

  /// Retrying later can succeed (keep the sale in the offline queue).
  @override
  bool get retryable => kind == 'network' || kind == 'failed';

  String message(bool te) => switch (kind) {
        'sign_in' => askodoxWords(te, 'సైన్ ఇన్ చేయండి.', 'Sign in first.'),
        // Owner 2026-11-20: this text shows on EVERY page (items, settings, quick bill), so it never claims a bill was
        // kept -- only the sale screen's own offline queue says that, after it really queued the bill.
        'network' => askodoxWords(te, 'ASKODOX సర్వర్ అందలేదు (ఇంటర్నెట్ లేదు లేదా నెమ్మదిగా ఉంది). మళ్ళీ నొక్కండి.', 'Could not reach ASKODOX (no or slow internet). Please tap again.'),
        'permission' => askodoxWords(te, 'ఈ పనికి మీకు అనుమతి లేదు.', 'Your role cannot do this.'),
        'not_found' => askodoxWords(te, 'కనబడలేదు.', 'Not found.'),
        // Owner 2026-12-04 (app audit): server words shown in English on a Telugu screen. Known codes get their own
        // words here; others still show the server's sentence.
        _ when te && code == 'code' => 'ఇది షాప్ ఆర్డర్ QR కాదు. షాప్ / టేబుల్ మీద ఉన్న QR ఫోటో తీయండి.',
        _ => detail.isNotEmpty ? detail : (askodoxWords(te, 'కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'That did not work. Please try again.')),
      };
}

/// The server's first-day job chips come in Telugu; a page in another language shows them in that language. A job someone
/// typed is never in this list and stays as they wrote it.
const _firstChips = <String, String>{
  'టేబుల్స్ శుభ్రం చేయి': 'Clean the tables',
  'కూరగాయలు తీసుకురా': 'Bring the vegetables',
  'గ్యాస్ సిలిండర్ చూడు': 'Check the gas cylinder',
  'పార్సిల్ డెలివరీ ఇవ్వు': 'Deliver the parcel',
  'షెల్ఫ్‌లు సర్దు': 'Arrange the shelves',
  'స్టాక్ లెక్కపెట్టు': 'Count the stock',
  'హోమ్ డెలివరీ ఇవ్వు': 'Do the home delivery',
  'షాప్ శుభ్రం చేయి': 'Clean the shop',
  'స్టాక్ చూడు': 'Check the stock',
  'డెలివరీ ఇవ్వు': 'Do the delivery',
  'బ్యాంక్‌లో డబ్బు వేయి': 'Put the money in the bank',
};

String askodoxFirstChip(String title) {
  final en = askodoxWordsLanguage.isEmpty || askodoxWordsLanguage == 'te' ? null : _firstChips[title.trim()];
  return en == null ? title : askodoxWordsFor(en);
}

/// All POS calls; every one is token-proven, the server checks the role.
class AskodoxPosRepository {
  AskodoxPosRepository(this._client, {this.authToken, this.onWork});
  final ApiClient _client;
  final String? authToken;

  /// A bill of this shop was just made on this phone, by the person standing there (owner 2026-12-27, shop_place_taker.dart).
  /// Never for a bill sent later: it may go up from home.
  final void Function(String businessId)? onWork;

  Future<AskodoxJson> _made(String id, Future<AskodoxJson> bill, {bool here = true}) async {
    final out = await bill;
    if (here) onWork?.call(id);
    return out;
  }

  ApiRequestOptions _opts([Map<String, Object?> query = const {}, Duration timeout = const Duration(seconds: 20),
          Map<String, String> headers = const {}]) =>
      ApiRequestOptions(authToken: authToken, timeout: timeout, query: query, headers: headers);

  Never _fail(ApiError<Object?> error) {
    final status = error.failure.statusCode;
    var code = '';
    var extra = const <String, Object?>{};
    try {
      final body = jsonDecode('${error.failure.cause}');
      if (body is Map && body['detail'] is Map) {
        code = '${(body['detail'] as Map)['code'] ?? ''}';
        extra = askodoxPosMap(body['detail']);
      }
    } catch (_) {}
    // A refused action (not a network blip): the guide on the left offers help with it.
    if (status == 400 || status == 409 || status == 422 || status == 403) {
      final reason = (error.failure.message ?? '').trim();
      AskodoxGuideNudges.instance.reportError(
          reason.isEmpty ? 'The server did not accept this.' : reason,
          reason.isEmpty ? askodoxTalk('సర్వర్ దీన్ని అంగీకరించలేదు.') : reason);
    }
    throw AskodoxPosException(
        switch (status) {
          401 => 'sign_in',
          403 => 'permission',
          404 => 'not_found',
          409 => 'conflict',
          402 => 'limit', // the plan's share or the credits are used up: sending it again does not help
          null => 'network',
          400 || 413 || 422 => 'rejected',
          _ => 'failed',
        },
        error.failure.message ?? '',
        code,
        extra);
  }

  Future<AskodoxJson> _send(String method, String path,
      {Object? body,
      Map<String, Object?> query = const {},
      Duration timeout = const Duration(seconds: 20),
      Map<String, String> headers = const {}}) async {
    if (authToken == null) throw const AskodoxPosException('sign_in');
    final opts = _opts(query, timeout, headers);
    Future<ApiResult<Object?>> once() async => switch (method) {
          'GET' => await _client.get<Object?>(path, options: opts),
          'POST' => await _client.post<Object?>(path, body: body, options: opts),
          'PATCH' => await _client.patch<Object?>(path, body: body, options: opts),
          'PUT' => await _client.put<Object?>(path, body: body, options: opts),
          _ => await _client.delete<Object?>(path, options: opts),
        };
    var result = await once();
    // A network blip on a read or a repeat-safe save (GET / PUT) is tried once more by itself before the person is told.
    // Never a photo or a file: its first copy may still be going up on the same weak line.
    if (result is ApiError<Object?> && result.failure.statusCode == null &&
        (method == 'GET' || (method == 'PUT' && jsonEncode(body).length < 50 * 1024))) {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      result = await once();
    }
    askodoxListsAfterSave(this, method, path);
    if (result is ApiError<Object?>) _fail(result);
    return askodoxPosMap((result as ApiSuccess<Object?>).data);
  }

  /// A video as the file it is (audit 2026-12-28, DT-05). A server without that door is asked at [old], with the video as text.
  Future<AskodoxJson> _sendVideo(String path, String old, AskodoxUpload video, Duration timeout) async {
    if (authToken == null) throw const AskodoxPosException('sign_in');
    final opts = _opts(const {}, timeout);
    final result = await askodoxSendFileOr<Object?>(_client, path,
        file: video,
        fields: {'mime': video.mime},
        options: opts,
        old: () async =>
            _client.post<Object?>(old, body: {'data': base64Encode(await video.read()), 'mime': video.mime}, options: opts));
    askodoxListsAfterSave(this, 'POST', old);
    if (result is ApiError<Object?>) _fail(result);
    return askodoxPosMap((result as ApiSuccess<Object?>).data);
  }

  String _b(String id) => '/api/pos/businesses/$id';

  final _saves = AskodoxSaveOnce();

  /// A save that must never be made twice (a bill, money, stock, a new person): the caller's own `client_txn_id`, else the same
  /// id for the same words until an answer came (save_once.dart).
  Future<AskodoxJson> _once(String path, AskodoxJson body, {Map<String, Object?> query = const {}}) =>
      '${body['client_txn_id'] ?? ''}'.isNotEmpty
          ? _send('POST', path, body: body, query: query)
          : _saves.save([path, body], (id) => _send('POST', path, body: {...body, 'client_txn_id': id}, query: query));

  // ---- One cart from many shops + safe pay (buyer_cart.py / escrow.py, owner 2026-12-11).
  /// Shop plans (owner 2026-12-16).
  Future<AskodoxJson> shopPlan(String id) => _send('GET', '${_b(id)}/shop-plan');
  Future<AskodoxJson> shopPlanUsed(String id, String kind, String ref) =>
      _send('POST', '${_b(id)}/shop-plan/used', body: {'kind': kind, 'ref': ref});
  Future<AskodoxJson> shopPlanGoOn(String id, bool on) => _send('PUT', '${_b(id)}/shop-plan/go-on', body: {'on': on});

  // ---- ONDC network shops (owner 2026-12-19; backend app/api/routes/ondc.py, design docs/designs/ondc-buyer/).
  Future<AskodoxJson> ondcMe() => _send('GET', '/api/ondc/me');

  /// The shop's real price for these items (nothing about the buyer is sent).
  Future<AskodoxJson> ondcQuote(AskodoxJson body) =>
      _send('POST', '/api/ondc/quote', body: body, timeout: const Duration(seconds: 25));

  /// The ONE yes. A different total from the shop = 409 `changed` with the new order view in the exception's extra.
  Future<AskodoxJson> ondcConfirm(String orderId, AskodoxJson body) =>
      _send('POST', '/api/ondc/orders/$orderId/confirm', body: body, timeout: const Duration(seconds: 45));
  Future<List<AskodoxJson>> ondcOrders() async => askodoxPosList((await _send('GET', '/api/ondc/orders'))['orders']);
  Future<AskodoxJson> ondcOrder(String orderId, {bool ask = true}) =>
      _send('GET', '/api/ondc/orders/$orderId', query: {'ask': ask}, timeout: const Duration(seconds: 20));
  Future<AskodoxJson> ondcCancel(String orderId, String reasonId) => _send('POST', '/api/ondc/orders/$orderId/cancel',
      body: {'reason_id': reasonId}, timeout: const Duration(seconds: 25));

  Future<AskodoxJson> cartView() => _send('GET', '/api/me/cart');
  Future<AskodoxJson> cartSet(String businessId, String productId, double qty, {String note = ''}) =>
      _send('POST', '/api/me/cart/items', body: {'business_id': businessId, 'product_id': productId, 'qty': qty, 'note': note});
  Future<AskodoxJson> cartClear({String businessId = ''}) =>
      _send('DELETE', '/api/me/cart', query: {if (businessId.isNotEmpty) 'business_id': businessId});
  Future<AskodoxJson> cartPreview(AskodoxJson body) => _send('POST', '/api/me/cart/checkout/preview', body: body);

  /// The buyer's one yes; a different totals_hash = 409 `changed` with the new preview in the exception's extra.
  Future<AskodoxJson> cartCheckout(AskodoxJson body) =>
      _send('POST', '/api/me/cart/checkout', body: body, timeout: const Duration(seconds: 40));
  Future<AskodoxJson> cartBasket(String basketId) => _send('GET', '/api/me/cart/baskets/$basketId');
  Future<AskodoxJson> escrowView(String basketId) => _send('GET', '/api/me/escrow/$basketId');

  /// received | problem.
  Future<AskodoxJson> escrowSays(String basketId, String orderId, String answer) =>
      _send('POST', '/api/me/escrow/$basketId/says', body: {'order_id': orderId, 'answer': answer});

  // ---- Due-date reminders from a paper photo (due_reminders.py, owner 2026-12-11).
  Future<AskodoxJson> dueRead(List<AskodoxJson> images) =>
      _send('POST', '/api/me/due/read', body: {'images': images}, timeout: const Duration(seconds: 60));
  Future<List<AskodoxJson>> dueList() async => askodoxPosList((await _send('GET', '/api/me/due'))['reminders']);
  Future<AskodoxJson> dueSave(AskodoxJson body) => _send('POST', '/api/me/due', body: body);
  Future<AskodoxJson> duePaid(String id) => _send('POST', '/api/me/due/$id/paid');
  Future<AskodoxJson> dueStop(String id) => _send('POST', '/api/me/due/$id/stop');
  Future<AskodoxJson> dueDelete(String id) => _send('DELETE', '/api/me/due/$id');

  // ---- Listing from photos, item Q&A, delivery promise, camera count -> stock (owner 2026-12-11).
  Future<AskodoxJson> listingPreview(String id, List<AskodoxJson> images, {String said = ''}) =>
      _send('POST', '${_b(id)}/listing/preview', body: {'images': images, 'said': said}, timeout: const Duration(seconds: 90));
  Future<AskodoxJson> listingSave(String id, AskodoxJson draft) => _send('POST', '${_b(id)}/listing/save', body: draft);
  Future<List<AskodoxJson>> itemQa(String businessId, String productId) async =>
      askodoxPosList((await _send('GET', '/api/pos/order-desk/items/$businessId/$productId/qa'))['qa']);
  Future<AskodoxJson> orderPromise(String businessId, {String kind = 'delivery', double? lat, double? lng}) =>
      _send('GET', '/api/pos/order-desk/promise',
          query: {'business_id': businessId, 'kind': kind, if (lat != null) 'lat': lat, if (lng != null) 'lng': lng});
  Future<AskodoxJson> stockFromCount(String id, String productId, double seen, {bool save = false}) =>
      _send('POST', '${_b(id)}/stock/from-count', body: {'product_id': productId, 'seen': seen, 'save': save});

  // ---- Bulk price change (pos_bulk_price.py, owner 2026-11-25): apply false = preview only. [shown] = the rows the person
  // saw before the yes; is one of their old prices another one by now, the server changes nothing (409 `prices_changed`).
  Future<AskodoxJson> bulkPrice(String id, AskodoxJson body, {bool apply = false, List<AskodoxJson> shown = const []}) => apply
      ? _once('${_b(id)}/prices/bulk', {
          ...body,
          'apply': true,
          if (shown.isNotEmpty) 'shown': {for (final r in shown) '${r['id']}': askodoxPosInt(r['old_paise'])},
        })
      : _send('POST', '${_b(id)}/prices/bulk', body: {...body, 'apply': false});

  // ---- Follow-up plans (followup_plans.py, owner 2026-12-01): one engine for every business.
  Future<AskodoxJson> followUpBoard(String id) => _send('GET', '${_b(id)}/follow-ups');
  Future<AskodoxJson> followUpTemplates(String id, {bool te = true}) =>
      _send('GET', '${_b(id)}/follow-ups/templates', query: {'lang': te ? 'te' : 'en'});
  Future<AskodoxJson> followUpCreate(String id, AskodoxJson body) => _send('POST', '${_b(id)}/follow-ups', body: body);
  Future<AskodoxJson> followUpRemind(String id, List<String> plans) =>
      _send('POST', '${_b(id)}/follow-ups/remind', body: {'plan_ids': plans});
  Future<AskodoxJson> followUpStatus(String id, String plan, String status) =>
      _send('POST', '${_b(id)}/follow-ups/$plan/status', body: {'status': status});
  Future<AskodoxJson> followUpWhatsApp(String id, String plan) => _send('GET', '${_b(id)}/follow-ups/$plan/whatsapp');
  Future<AskodoxJson> myFollowUps({bool te = true}) => _send('GET', '/api/me/follow-ups', query: {'lang': te ? 'te' : 'en'});
  Future<AskodoxJson> myFollowUpProgress() => _send('GET', '/api/me/follow-ups/progress');
  Future<AskodoxJson> myFollowUpCheck(String plan, String step, AskodoxJson body) =>
      _send('POST', '/api/me/follow-ups/$plan/steps/$step/check', body: body);
  Future<AskodoxJson> myFollowUpSettings(String plan, AskodoxJson body) =>
      _send('POST', '/api/me/follow-ups/$plan/settings', body: body);

  // ---- Hospital Kit (hospital_kit.py, owner 2026-12-01): OP tokens -> doctor -> prescription -> pharmacy.
  Map<String, Object?> _lang(bool te) => {'lang': te ? 'te' : 'en'};
  Future<AskodoxJson> opDoctors(String id, {bool te = true}) => _send('GET', '${_b(id)}/op/doctors', query: _lang(te));
  Future<AskodoxJson> opSaveDoctor(String id, AskodoxJson body) => _send('POST', '${_b(id)}/op/doctors', body: body);
  Future<AskodoxJson> opRemoveDoctor(String id, String doctor) => _send('DELETE', '${_b(id)}/op/doctors/$doctor');
  Future<AskodoxJson> opQueue(String id) => _send('GET', '${_b(id)}/op/queue');
  Future<AskodoxJson> opDeskToken(String id, AskodoxJson body) => _once('${_b(id)}/op/tokens', body);
  Future<AskodoxJson> opTokenStatus(String id, String token, String status) =>
      _send('POST', '${_b(id)}/op/tokens/$token/status', body: {'status': status});
  Future<AskodoxJson> opPatient(String id, String token) => _send('GET', '${_b(id)}/op/tokens/$token/patient');
  Future<AskodoxJson> opAllergies(String id, String token, String allergies) =>
      _send('POST', '${_b(id)}/op/tokens/$token/allergies', body: {'allergies': allergies});
  Future<AskodoxJson> opPrescribe(String id, String token, AskodoxJson body, {bool te = true}) =>
      _send('POST', '${_b(id)}/op/tokens/$token/prescription', body: body, query: _lang(te));
  Future<AskodoxJson> opPharmacy(String id) => _send('GET', '${_b(id)}/op/pharmacy');
  Future<AskodoxJson> opSuggest(String id, String text, {bool te = true}) =>
      _send('POST', '/api/hospital/$id/op/suggest', body: {'text': text}, query: _lang(te));
  Future<AskodoxJson> opMyToken(String id, AskodoxJson body) => _once('/api/hospital/$id/op/token', body);
  Future<AskodoxJson> myHealthHistory() => _send('GET', '/api/me/health-history');

  // ---- Family shopping list (family_lists.py, owner 2026-11-25): the caller's own lists only.
  static const _fam = '/api/me/family-lists';
  Future<List<AskodoxJson>> familyLists() async => askodoxPosList((await _send('GET', _fam))['lists']);
  Future<AskodoxJson> familyNew(String name) => _send('POST', _fam, body: {'name': name});
  Future<AskodoxJson> familyRename(String list, String name) => _send('PATCH', '$_fam/$list', body: {'name': name});
  Future<AskodoxJson> familyAdd(String list, List<String> texts) =>
      _send('POST', '$_fam/$list/items', body: {'texts': texts});
  Future<AskodoxJson> familyItem(String list, String item, AskodoxJson patch) =>
      _send('PATCH', '$_fam/$list/items/$item', body: patch);
  Future<AskodoxJson> familyItemDelete(String list, String item) => _send('DELETE', '$_fam/$list/items/$item');
  Future<AskodoxJson> familyClearDone(String list) => _send('POST', '$_fam/$list/items/clear-done');
  Future<AskodoxJson> familyAddPerson(String list, String phone, String label) =>
      _send('POST', '$_fam/$list/members', body: {'phone': phone, 'label': label});
  Future<AskodoxJson> familyRemovePerson(String list, String ref) => _send('DELETE', '$_fam/$list/members/$ref');

  // ---- Delivery jobs for the shop's own people (pos_delivery_jobs.py, owner plan 2026-11-24 step 1).
  Future<AskodoxJson> deliveryDraft(String id, String text) =>
      _send('POST', '${_b(id)}/delivery-jobs/draft', body: {'text': text});
  Future<AskodoxJson> deliveryCreate(String id, AskodoxJson body) => _once('${_b(id)}/delivery-jobs', body);

  /// [only] (here, in [myDeliveryJobs] and in [collectRequests]) = the one row a page is waiting for, not the whole list every
  /// few seconds. An older server does not know it and gives the list: the page looks for its row in the answer either way.
  Future<List<AskodoxJson>> deliveryJobs(String id, {String only = ''}) async =>
      askodoxPosList((await _send('GET', '${_b(id)}/delivery-jobs', query: {if (only.isNotEmpty) 'id': only}))['jobs']);
  Future<List<AskodoxJson>> deliveryPeople(String id) async =>
      askodoxPosList((await _send('GET', '${_b(id)}/delivery-jobs/people'))['people']);
  Future<AskodoxJson> deliveryDay(String id) => _send('GET', '${_b(id)}/delivery-jobs/day');
  Future<AskodoxJson> deliveryGive(String id, String jobId, String person) =>
      _send('POST', '${_b(id)}/delivery-jobs/$jobId/give', body: {'person': person});
  Future<AskodoxJson> myDeliveryJobs({String only = ''}) =>
      _send('GET', '/api/me/delivery-jobs', query: {if (only.isNotEmpty) 'id': only});
  Future<AskodoxJson> answerDeliveryJob(String jobId, String answer) =>
      _send('POST', '/api/me/delivery-jobs/$jobId/answer', body: {'answer': answer});
  Future<AskodoxJson> stepDeliveryJob(String jobId, String step, {String money = '', String code = '', String noCode = ''}) =>
      _send('POST', '/api/me/delivery-jobs/$jobId/step',
          body: {'step': step, 'money': money, if (code.isNotEmpty) 'code': code, if (noCode.isNotEmpty) 'no_code': noCode});
  /// The shop sent the customer the tracking text with the delivery code: from now on "done" needs that code.
  Future<AskodoxJson> deliveryShared(String id, String jobId) => _send('POST', '${_b(id)}/delivery-jobs/$jobId/shared');
  /// Change at the door (owner 2026-12-25): the delivery person has the change (yes / shop / no); what the customer gave.
  Future<AskodoxJson> riderChange(String jobId, String has) =>
      _send('POST', '/api/me/delivery-jobs/$jobId/change', body: {'has': has});
  Future<AskodoxJson> cashAtDoor(String jobId, int givenPaise, {bool noChange = false}) =>
      _send('POST', '/api/me/delivery-jobs/$jobId/door', body: {'given_paise': givenPaise, 'no_change': noChange});
  Future<AskodoxJson> cashNote(String orderId, int notePaise) =>
      _send('POST', '/api/pos/order-desk/mine/$orderId/cash-note', body: {'note_paise': notePaise});
  Future<AskodoxJson> changeAnswer(String orderId, String answer, {required int seenGiven, required int seenBack, int given = 0}) =>
      _send('POST', '/api/pos/order-desk/mine/$orderId/change', body: {
        'answer': answer,
        'seen_given_paise': seenGiven,
        'seen_back_paise': seenBack,
        'given_paise': given,
      });
  Future<AskodoxJson> changePaid(String biz, String orderId) => _send('POST', '${_b(biz)}/desk/orders/$orderId/change-paid');
  // ---- Keep the goods, pay less (fair_deal.py, owner 2026-12-25).
  Future<AskodoxJson> fairReport(String orderId, String kind, {List<int> lines = const [], List<String> photos = const []}) =>
      _send('POST', '/api/pos/order-desk/mine/$orderId/fair',
          body: {'kind': kind, 'lines': lines, 'photos': photos}, timeout: const Duration(seconds: 60));
  Future<AskodoxJson> fairAnswer(String orderId, String id, String answer, {required int seen, int amount = 0}) =>
      _send('POST', '/api/pos/order-desk/mine/$orderId/fair/$id/answer', body: {'answer': answer, 'seen_paise': seen, 'amount_paise': amount});
  Future<AskodoxJson> fairGot(String orderId, String id, String answer, {required int seen, int amount = 0}) =>
      _send('POST', '/api/pos/order-desk/mine/$orderId/fair/$id/got', body: {'answer': answer, 'seen_paise': seen, 'amount_paise': amount});
  // ---- Care for a troubled order (order_care.py, owner 2026-12-26).
  Future<AskodoxJson> orderCare(String orderId) => _send('GET', '/api/me/order-care/orders/$orderId');
  Future<AskodoxJson> orderCareAnswer(String id, String answer, {int amount = 0, String words = ''}) =>
      _send('POST', '/api/me/order-care/$id', body: {'answer': answer, 'amount_paise': amount, 'words': words});
  Future<AskodoxJson> orderCareTalk(String orderId, String text, {String talkId = '', required String language}) =>
      _send('POST', '/api/me/order-care/talk',
          body: {'order_id': orderId, 'text': text, 'talk_id': talkId, 'language': language}, timeout: const Duration(seconds: 60));
  Future<AskodoxJson> shopCare(String biz) => _send('GET', '${_b(biz)}/care');
  Future<AskodoxJson> shopCareAnswer(String biz, String id, String answer, {required int seen, String words = '', int amount = 0}) =>
      _send('POST', '${_b(biz)}/care/$id', body: {'answer': answer, 'seen_paise': seen, 'words': words, 'amount_paise': amount});
  Future<AskodoxJson> riderRefused(String jobId) => _send('POST', '/api/me/delivery-jobs/$jobId/refused');
  Future<AskodoxJson> shopFair(String biz) => _send('GET', '${_b(biz)}/fair');
  Future<AskodoxJson> shopFairRule(String biz, AskodoxJson rule) => _send('PUT', '${_b(biz)}/fair/rule', body: rule);
  Future<AskodoxJson> shopFairDecide(String biz, String id, String answer, {required int seen, int amount = 0, String reason = ''}) =>
      _send('POST', '${_b(biz)}/fair/$id/decide', body: {'answer': answer, 'seen_paise': seen, 'amount_paise': amount, 'reason': reason});
  Future<AskodoxJson> shopFairPaid(String biz, String id, String how, int seen) =>
      _send('POST', '${_b(biz)}/fair/$id/paid', body: {'how': how, 'seen_paise': seen});
  Future<AskodoxJson> shopFairPhoto(String biz, String id, String pid) => _send('GET', '${_b(biz)}/fair/$id/photo/$pid');
  Future<AskodoxJson> collectDeliveryJob(String jobId) => _send('POST', '/api/me/delivery-jobs/$jobId/collect');
  Future<AskodoxJson> setWorkStatus(String colour) => _send('PUT', '/api/me/work-status', body: {'colour': colour});

  // ---- Workers under an authority (workforce.py, owner plan 2026-11-24 steps 3-6).
  Future<AskodoxJson> myWork() => _send('GET', '/api/me/work');
  Future<AskodoxJson> saveMyWork(AskodoxJson body) => _send('PUT', '/api/me/work', body: body);
  Future<AskodoxJson> answerWorkInvite(String bizId, bool accept) =>
      _send('POST', '/api/me/work/links/$bizId', body: {'accept': accept});
  Future<AskodoxJson> leaveWork(String bizId) => _send('POST', '/api/me/work/links/$bizId/leave');
  Future<AskodoxJson> workDocCode(String bizId) => _send('POST', '/api/me/work/links/$bizId/doc-code');
  Future<AskodoxJson> addWorkDoc(String kind, String b64, String mime) =>
      _send('POST', '/api/me/work/docs', body: {'kind': kind, 'image_base64': b64, 'mime': mime});
  Future<AskodoxJson> workOrders() => _send('GET', '/api/me/work/orders');
  Future<AskodoxJson> answerWorkOrder(String id, bool accept) =>
      _send('POST', '/api/me/work/orders/$id/answer', body: {'accept': accept});
  Future<AskodoxJson> workOrderDone(String id) => _send('POST', '/api/me/work/orders/$id/done');
  Future<AskodoxJson> workShareReceived(String id) => _send('POST', '/api/me/work/orders/$id/share-received');
  Future<AskodoxJson> siteAttendance(String postingId, double? lat, double? lon) => _send(
      'POST', '/api/me/work/postings/$postingId/attendance', body: {'method': 'face_live', 'lat': lat, 'lon': lon});
  Future<AskodoxJson> hireTypes() => _send('GET', '/api/hire/work-types');
  /// Where the work is, to about 100 m: enough for "nearest first", and a web address is kept in logs.
  Future<AskodoxJson> hireOptions(String workType, {double? lat, double? lng}) => _send('GET', '/api/hire/options', query: {
        'work_type': workType,
        if (lat != null && lng != null) ...{'lat': lat.toStringAsFixed(3), 'lon': lng.toStringAsFixed(3)},
      });
  Future<AskodoxJson> hirePlace(AskodoxJson body) => _send('POST', '/api/hire/orders', body: body);
  Future<AskodoxJson> hireOrders() => _send('GET', '/api/hire/orders');
  Future<AskodoxJson> hireComplain(String id, String text) =>
      _send('POST', '/api/hire/orders/$id/complaint', body: {'text': text});
  Future<AskodoxJson> hireRate(String id, int stars) => _send('POST', '/api/hire/orders/$id/rating', body: {'stars': stars});
  String _w(String id) => '${_b(id)}/workforce';
  Future<AskodoxJson> workforce(String id) => _send('GET', _w(id));
  Future<AskodoxJson> setWorkforce(String id, AskodoxJson body) => _send('PUT', _w(id), body: body);
  Future<AskodoxJson> workerCards(String id) => _send('GET', '${_w(id)}/cards');
  Future<AskodoxJson> inviteWorker(String id, String worker, String asks) =>
      _send('POST', '${_w(id)}/invite', body: {'worker': worker, 'asks': asks});
  Future<AskodoxJson> removeWorker(String id, String worker) => _send('POST', '${_w(id)}/team/$worker/remove');
  Future<AskodoxJson> setWorkerChecks(String id, String worker, Map<String, bool> checks) =>
      _send('PUT', '${_w(id)}/team/$worker/checks', body: {'checks': checks});
  Future<AskodoxJson> openWorkerDocs(String id, String worker, String code) =>
      _send('POST', '${_w(id)}/team/$worker/docs', body: {'code': code});
  Future<AskodoxJson> workerDoc(String id, String worker, String docId) => _send('GET', '${_w(id)}/team/$worker/docs/$docId');
  Future<AskodoxJson> workforceOrders(String id) => _send('GET', '${_w(id)}/orders');
  Future<AskodoxJson> assignWorkOrder(String id, String orderId, String worker, {String money = ''}) =>
      _send('POST', '${_w(id)}/orders/$orderId/assign', body: {'worker': worker, 'money': money});
  Future<AskodoxJson> recordWorkShare(String id, String orderId, int paise) =>
      _send('POST', '${_w(id)}/orders/$orderId/share', body: {'paise': paise});
  Future<AskodoxJson> workforcePostings(String id) => _send('GET', '${_w(id)}/postings');
  Future<AskodoxJson> addPosting(String id, AskodoxJson body) => _send('POST', '${_w(id)}/postings', body: body);

  Future<AskodoxJson> meta() => _send('GET', '/api/pos/meta');
  Future<List<AskodoxJson>> businesses() async => askodoxPosList((await _send('GET', '/api/pos/businesses'))['businesses']);
  Future<AskodoxJson> createBusiness(AskodoxJson body) => _send('POST', '/api/pos/businesses', body: body);
  Future<AskodoxJson> business(String id) => _send('GET', _b(id));
  /// Shop name only (owner 2026-11-14: a typo at creation must be fixable). Backend: PATCH /businesses/{id}.
  /// Owner only: open | paused | closed (listings hide, self-shopping / table QR refuse; nothing is deleted).
  Future<AskodoxJson> setBusinessStatus(String id, String status, {String note = ''}) =>
      _send('POST', '${_b(id)}/status', body: {'status': status, 'note': note});
  // ---- Front desk (pos_frontdesk.py): QR menu -> customer order -> kitchen -> bill. Customer calls need only sign-in.
  Future<AskodoxJson> deskResolve(String code) => _send('GET', '/api/pos/order-desk/resolve', query: {'code': code});
  Future<AskodoxJson> deskAssist(String code, String text, List<AskodoxJson> cart, {bool te = true}) =>
      _send('POST', '/api/pos/order-desk/assist', body: {'code': code, 'text': text, 'cart': cart, 'te': te});
  /// Shops with a menu whose name contains [q] (the search box beside the QR photo).
  /// ASKODOX Shopping: shops on ASKODOX (name / menu) + the affiliate items for what was searched.
  /// [lat] / [lng] = the person's place: the nearest ASKODOX shops come first (owner 2026-11-19).
  Future<AskodoxJson> shopping(String q, {double? lat, double? lng}) => _send('GET', '/api/pos/shopping',
      query: {'q': q, if (lat != null && lng != null) 'lat': '$lat', if (lat != null && lng != null) 'lng': '$lng'});
  Future<List<AskodoxJson>> deskShops(String q) async =>
      askodoxPosList((await _send('GET', '/api/pos/order-desk/shops', query: {'q': q}))['shops']);
  Future<AskodoxJson> deskPlace(AskodoxJson body) => _send('POST', '/api/pos/order-desk/orders', body: body);
  // Table reservation ahead of time (owner 2026-11-19).
  Future<AskodoxJson> freeTables(String biz, String atIso, int people) =>
      _send('GET', '/api/pos/order-desk/$biz/tables/free', query: {'at': atIso, 'people': '$people'});
  Future<AskodoxJson> reserveTable(String biz, AskodoxJson body) => _send('POST', '/api/pos/order-desk/$biz/reservations', body: body);
  Future<List<AskodoxJson>> myReservations() async =>
      askodoxPosList((await _send('GET', '/api/pos/me/reservations'))['reservations']);
  Future<AskodoxJson> cancelMyReservation(String id) => _send('POST', '/api/pos/me/reservations/$id/cancel');
  Future<List<AskodoxJson>> shopReservations(String biz) async =>
      askodoxPosList((await _send('GET', '${_b(biz)}/reservations'))['reservations']);
  Future<AskodoxJson> shopReservationStatus(String biz, String id, String status) =>
      _send('POST', '${_b(biz)}/reservations/$id/status', body: {'status': status});
  // Automations (owner 2026-11-26): what ASKODOX noticed. Drafts only -- nothing here orders, pays or messages.
  Future<List<AskodoxJson>> buyerAutomations() async => askodoxPosList((await _send('GET', '/api/automations/buyer'))['cards']);
  Future<AskodoxJson> shopAutomations(String biz) => _send('GET', '${_b(biz)}/automations');
  /// Morning brief (owner 2026-11-27): at most three things for today; read only.
  Future<AskodoxJson> myBrief() => _send('GET', '/api/me/morning-brief');
  Future<AskodoxJson> shopBrief(String biz) => _send('GET', '${_b(biz)}/morning-brief');
  /// Today's tip answer (owner 2026-12-17): 'yes' / 'no' / 'stop'; a no returns the next tip.
  Future<AskodoxJson> briefTipChoice(String biz, String tipId, String choice) =>
      _send('POST', '${_b(biz)}/morning-brief/tip', body: {'tip_id': tipId, 'choice': choice});
  /// Shop auto-setup (owner 2026-12-04): name (+ area) -> the whole setup as a preview; board photo -> its name;
  /// create = the shop + its details in one go, only after the person said yes.
  Future<AskodoxJson> autoSetupGuess(String name, {String place = '', String words = ''}) =>
      _send('POST', '/api/pos/auto-setup/guess', body: {'name': name, 'place': place, 'words': words});
  Future<AskodoxJson> autoSetupBoard(String data, String mime) =>
      _send('POST', '/api/pos/auto-setup/board', body: {'data': data, 'mime': mime}, timeout: const Duration(seconds: 60));
  Future<AskodoxJson> autoSetupCreate(AskodoxJson body) => _send('POST', '/api/pos/auto-setup/create', body: body);
  /// The shop-ready agent (owner 2027-01-01): every item of this kind of shop with a rate estimate + details; yes = all of it at once.
  Future<AskodoxJson> shopReady(String id) => _send('GET', '/api/pos/auto-setup/ready/$id');
  Future<AskodoxJson> shopReadyYes(String id, List<AskodoxJson> items, {int? rateBp}) =>
      _send('POST', '/api/pos/auto-setup/ready/$id', body: {'items': items, if (rateBp != null) 'rate_bp': rateBp}, timeout: const Duration(seconds: 60));
  /// Agents Meeting (owner 2026-12-04): each agent reports + one yes / no; read only, free.
  Future<AskodoxJson> myMeeting() => _send('GET', '/api/me/meeting');
  Future<AskodoxJson> shopMeeting(String biz) => _send('GET', '${_b(biz)}/meeting');
  /// Skill Engine (owner 2026-12-04): skills ASKODOX made for the person; they only say yes / no / stop.
  Future<AskodoxJson> mySkills({required bool te}) => _send('GET', '/api/me/skills', query: {'language': te ? 'te' : 'en'});
  Future<AskodoxJson> skill(String id, {required bool te}) =>
      _send('GET', '/api/me/skills/$id', query: {'language': te ? 'te' : 'en'});
  Future<AskodoxJson> skillAct(String id, String act, {required bool te, String said = ''}) => _send(
      'POST', '/api/me/skills/$id/$act',
      body: {'language': te ? 'te' : 'en', if (act == 'no') 'said': said},
      timeout: Duration(seconds: act == 'no' || act == 'run' ? 60 : 20));
  Future<AskodoxJson> skillTime(String id, String at, {required bool te}) =>
      _send('POST', '/api/me/skills/$id/time', body: {'at': at, 'language': te ? 'te' : 'en'});
  /// The person's own words -> ONE draft auto job (nothing runs before their yes). Tester 2026-12-11: example chips.
  Future<AskodoxJson> skillDraft(String words, {required bool te}) => _send('POST', '/api/me/skills/draft',
      body: {'words': words, 'language': te ? 'te' : 'en'}, timeout: const Duration(seconds: 60));
  Future<AskodoxJson> skillFromReady(String templateId, {required bool te}) =>
      _send('POST', '/api/me/skills/ready/$templateId', body: {'language': te ? 'te' : 'en'});
  Future<AskodoxJson> lowStockDraft(String biz, String supplierId) =>
      _send('POST', '${_b(biz)}/automations/low-stock/draft', body: {'supplier_id': supplierId});
  Future<AskodoxJson> automationDismiss(String kind, String ref, {bool forever = false}) =>
      _send('POST', '/api/automations/dismiss', body: {'kind': kind, 'ref': ref, 'forever': forever});
  /// Phone health: sent only after the person pressed "పంపు" for this report (`consent` true in the body).
  Future<AskodoxJson> phoneHealthReport(AskodoxJson body) => _send('POST', '/api/me/phone-health/report', body: body);
  // Sign-up interview (owner 2026-12-06): talk -> draft of Me + My Business -> review -> ONE yes -> fitting features.
  Future<AskodoxJson> interviewState() => _send('GET', '/api/me/interview');
  Future<AskodoxJson> interviewStart(String name, String language, {bool restart = false}) =>
      _send('POST', '/api/me/interview/start', body: {'name': name, 'language': language, 'restart': restart});
  Future<AskodoxJson> interviewAnswer(String text, {String place = '', int seen = -1}) =>
      _send('POST', '/api/me/interview/answer', body: {'text': text, 'place': place, 'seen': seen});
  Future<AskodoxJson> interviewPin(double lat, double lng, {String label = '', String ref = '', bool fromMap = false}) =>
      _send('POST', '/api/me/interview/pin', body: {'lat': lat, 'lng': lng, 'label': label, 'ref': ref, if (fromMap) 'by': 'map'});
  Future<AskodoxJson> interviewShow() => _send('POST', '/api/me/interview/show');
  Future<AskodoxJson> interviewChange(String text, {String place = ''}) =>
      _send('POST', '/api/me/interview/change', body: {'text': text, 'place': place});
  Future<AskodoxJson> interviewRemove(String ref) => _send('POST', '/api/me/interview/remove', body: {'ref': ref});
  Future<AskodoxJson> interviewSetState(String ref, String stateCode) =>
      _send('POST', '/api/me/interview/state', body: {'ref': ref, 'state_code': stateCode});
  Future<AskodoxJson> interviewConfirm() => _send('POST', '/api/me/interview/confirm');
  Future<AskodoxJson> interviewSkip() => _send('POST', '/api/me/interview/skip');
  // Guide session (owner 2026-11-26): adaptive questions; nothing is kept without `consent`, a short time is never refused.
  Future<AskodoxJson> guideSession(String language) => _send('GET', '/api/me/guide-session', query: {'language': language});
  Future<AskodoxJson> guideStart(int minutes, {bool tester = false}) =>
      _send('POST', '/api/me/guide-session/start', body: {'minutes': minutes, if (tester) 'tester': true});
  Future<AskodoxJson> guideConsent(bool consent) => _send('POST', '/api/me/guide-session/consent', body: {'consent': consent});
  Future<AskodoxJson> guideTurn(String answer, String language,
          {bool askedWhy = false, bool notUnderstood = false, bool skip = false}) =>
      _send('POST', '/api/me/guide-session/turn',
          body: {'answer': answer, 'language': language, 'asked_why': askedWhy, 'not_understood': notUnderstood, 'skip': skip},
          timeout: const Duration(seconds: 40));
  Future<AskodoxJson> guideArrangement() => _send('GET', '/api/me/guide-session/arrangement');
  Future<AskodoxJson> guidePause() => _send('POST', '/api/me/guide-session/pause');
  Future<AskodoxJson> guideDeleteFacts({String? topic}) =>
      _send('DELETE', '/api/me/guide-session/facts', query: {if (topic != null) 'topic': topic});
  Future<List<AskodoxJson>> guideReminders(String language) async =>
      askodoxPosList((await _send('GET', '/api/me/guide-reminders', query: {'language': language}))['reminders']);
  Future<AskodoxJson> guideDismiss(String ref, {bool forever = false}) =>
      _send('POST', '/api/me/guide-reminders/dismiss', body: {'ref': ref, 'forever': forever});
  /// A need the app cannot meet yet; sent only after the person ticked `consent`, without any name.
  Future<AskodoxJson> featureRequest(String text, {required bool consent, bool tellMe = false}) =>
      _send('POST', '/api/me/feature-requests', body: {'text': text, 'consent': consent, 'tell_me': tellMe});
  Future<List<AskodoxJson>> deskMine() async => askodoxPosList((await _send('GET', '/api/pos/order-desk/mine'))['orders']);
  Future<AskodoxJson> deskMineOne(String id) => _send('GET', '/api/pos/order-desk/mine/$id');
  /// The customer's choice: 'cash' (pay at the counter / table) or 'online' (the shop's own UPI).
  Future<AskodoxJson> deskPayChoice(String id, String choice) =>
      _send('POST', '/api/pos/order-desk/mine/$id/pay-choice', body: {'choice': choice});
  /// Owner 2026-12-22 (money first only when the shop asks): the buyer says "కట్టాను"; the shop answers yes / no / later /
  /// returned; the shop's own rule = which kinds are paid first ([] = on arrival).
  Future<AskodoxJson> deskSaidPaid(String id) => _send('POST', '/api/pos/order-desk/mine/$id/paid');
  Future<AskodoxJson> deskPayAnswer(String biz, String id, String answer) =>
      _send('POST', '${_b(biz)}/desk/orders/$id/pay-first', body: {'answer': answer});
  Future<AskodoxJson> orderRules(String biz) => _send('GET', '${_b(biz)}/order-rules');
  Future<AskodoxJson> savePayFirst(String biz, List<String> kinds) =>
      _send('PUT', '${_b(biz)}/order-rules', body: {'pay_first': kinds});
  Future<AskodoxJson> dispatchPayWhen(String when) => _send('PUT', '/api/dispatch/pay-when', body: {'when': when});
  Future<AskodoxJson> deskMyRequests(String orderId) => _send('GET', '/api/pos/order-desk/mine/$orderId/requests');
  Future<AskodoxJson> deskAsk(String orderId, {List<String> kinds = const [], String text = ''}) =>
      _send('POST', '/api/pos/order-desk/mine/$orderId/requests', body: {'kinds': kinds, 'text': text});
  Future<AskodoxJson> deskRequests(String biz) => _send('GET', '${_b(biz)}/desk/requests');
  Future<AskodoxJson> deskRequestDone(String biz, String id) => _send('POST', '${_b(biz)}/desk/requests/$id/done');
  // Table watch (owner 2026-11-27): who is sitting and for how long, from the table QR. No camera.
  Future<AskodoxJson> tableWatch(String biz) => _send('GET', '${_b(biz)}/desk/table-watch');
  Future<AskodoxJson> tableWatchSeen(String biz, String table) => _send('POST', '${_b(biz)}/desk/table-watch/$table/seen');
  Future<AskodoxJson> tableWatchFree(String biz, String table) => _send('POST', '${_b(biz)}/desk/table-watch/$table/free');
  Future<AskodoxJson> tableWatchClean(String biz, String table) => _send('POST', '${_b(biz)}/desk/table-watch/$table/clean');
  Future<AskodoxJson> tableReport(String biz, int days) =>
      _send('GET', '${_b(biz)}/desk/table-report', query: {'days': '$days'});
  Future<AskodoxJson> tableWaitAdd(String biz, {String name = '', int people = 2, String phone = ''}) =>
      _send('POST', '${_b(biz)}/desk/table-wait', body: {'name': name, 'people': people, 'phone': phone});
  Future<AskodoxJson> tableWaitCall(String biz, String wait, String table) =>
      _send('POST', '${_b(biz)}/desk/table-wait/$wait/call', body: {'table_id': table});
  Future<AskodoxJson> tableWaitSeat(String biz, String wait) => _send('POST', '${_b(biz)}/desk/table-wait/$wait/seat');
  Future<AskodoxJson> tableWaitLeft(String biz, String wait) => _send('POST', '${_b(biz)}/desk/table-wait/$wait/left');
  Future<AskodoxJson> deskRequestSettings(String biz) => _send('GET', '${_b(biz)}/desk/request-settings');
  Future<AskodoxJson> deskRequestSettingsSave(String biz, {List<String>? off, List<AskodoxJson>? custom}) =>
      _send('PUT', '${_b(biz)}/desk/request-settings', body: {if (off != null) 'off': off, if (custom != null) 'custom': custom});
  Future<AskodoxJson> deskCancelMine(String id) => _send('POST', '/api/pos/order-desk/mine/$id/cancel');
  /// Owner 2026-12-12: the buyer's one tap "అందింది / I got it" -- Handed over / Served / Delivered.
  Future<AskodoxJson> deskReceivedMine(String id) => _send('POST', '/api/pos/order-desk/mine/$id/received');
  Future<AskodoxJson> deskOrders(String biz, {String lane = 'active'}) =>
      _send('GET', '${_b(biz)}/desk/orders', query: {'lane': lane});
  Future<AskodoxJson> deskStaffPlace(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/desk/orders', body: body);
  /// One tap = the whole counter order (fast_order.py) -> {order, token, job, riders, place_known, problems}.
  /// [here] false = kept and sent later, maybe from another place.
  Future<AskodoxJson> deskFast(String biz, AskodoxJson body, {bool here = true}) =>
      _made(biz, _send('POST', '${_b(biz)}/desk/fast-order', body: body), here: here);
  /// The delivery person + tracking link of any delivery order; [rider] null = ASKODOX asks the shop's own people.
  Future<AskodoxJson> deskRide(String biz, String id, {String? rider}) =>
      _send('POST', '${_b(biz)}/desk/orders/$id/ride', body: {if (rider != null) 'rider': rider});
  /// The deliveries going on now, for the counter page -> {deliveries: [...]}.
  Future<AskodoxJson> deskDeliveries(String biz) => _send('GET', '${_b(biz)}/desk/deliveries');
  /// Where the delivery goes, said after it was sent; [phone] when a number was said too, [lat] + [lng] when it was shown
  /// on the map (the words may then be empty: the place written before stays).
  Future<AskodoxJson> deskSayPlace(String biz, String id, String text, {String phone = '', double? lat, double? lng}) =>
      _send('POST', '${_b(biz)}/desk/orders/$id/place',
          body: {'text': text, if (phone.isNotEmpty) 'phone': phone, if (lat != null && lng != null) ...{'lat': lat, 'lng': lng}});
  /// Earlier delivery customers (name, address, map pin) -> {receivers: [...], shop_pin}; [phone] = the digits typed so far.
  Future<AskodoxJson> deskReceivers(String biz, {String phone = ''}) =>
      _send('GET', '${_b(biz)}/desk/receivers', query: {if (phone.isNotEmpty) 'phone': phone});
  Future<AskodoxJson> deskConfirm(String biz, String id, Map<String, bool> decisions) =>
      _send('POST', '${_b(biz)}/desk/orders/$id/confirm', body: {'decisions': decisions});
  /// The answer to "are these link orders real?" (`link_ask` of the orders list) -> {refused, left}.
  Future<AskodoxJson> deskLinkOrders(String biz, {List<String> refuse = const [], List<String> keep = const []}) =>
      _send('POST', '${_b(biz)}/desk/link-orders', body: {'refuse': refuse, 'keep': keep});
  Future<AskodoxJson> deskReject(String biz, String id, String reason) =>
      _send('POST', '${_b(biz)}/desk/orders/$id/reject', body: {'reason': reason});
  // ---- Price talk with the shop (pos_bargain.py, owner 2026-12-05).
  Future<AskodoxJson> bargainOffer(String biz, String productId, double qty, int pricePaise) => _send(
      'POST', '/api/pos/order-desk/$biz/bargain', body: {'product_id': productId, 'qty': qty, 'price_paise': pricePaise});
  Future<AskodoxJson> myBargains([String shop = '']) =>
      _send('GET', '/api/pos/order-desk/bargains/mine', query: {if (shop.isNotEmpty) 'shop': shop});
  Future<AskodoxJson> bargainAnswer(String id, bool yes) =>
      _send('POST', '/api/pos/order-desk/bargains/$id/answer', body: {'yes': yes});
  Future<AskodoxJson> shopBargains(String biz) => _send('GET', '${_b(biz)}/bargains');
  Future<AskodoxJson> shopBargainDecide(String biz, String id, String answer, [int pricePaise = 0]) =>
      _send('POST', '${_b(biz)}/bargains/$id/decide', body: {'answer': answer, 'price_paise': pricePaise});
  Future<AskodoxJson> shopBargainRulesSay(String biz, String text) =>
      _send('POST', '${_b(biz)}/bargain-rules/say', body: {'text': text});
  // ---- Buy together (pos_group_buy.py, owner 2026-12-05).
  Future<AskodoxJson> groupBuyInfo(String biz, String productId) =>
      _send('GET', '/api/pos/order-desk/$biz/group-buy/info', query: {'product': productId});
  Future<AskodoxJson> groupBuyStart(String biz, String productId, double qty) =>
      _send('POST', '/api/pos/order-desk/$biz/group-buy', body: {'product_id': productId, 'qty': qty});
  Future<AskodoxJson> groupBuysMine() => _send('GET', '/api/pos/group-buys/mine');
  Future<AskodoxJson> groupBuyJoin(String code, double qty) =>
      _send('POST', '/api/pos/group-buys/$code/join', body: {'qty': qty});
  // ---- Packing photo + the customer's yes / no before the order leaves (pos_pack_check.py, owner 2026-12-05).
  Future<AskodoxJson> deskPackPhoto(String biz, String id, List<String> photos) => _send(
      'POST', '${_b(biz)}/desk/orders/$id/pack-photo', body: {'photos': photos}, timeout: const Duration(seconds: 60));
  Future<AskodoxJson> myPack(String id) => _send('GET', '/api/pos/order-desk/mine/$id/pack');
  Future<AskodoxJson> myPackPhoto(String id, String pid) => _send('GET', '/api/pos/order-desk/mine/$id/pack/photo/$pid');
  Future<AskodoxJson> myPackAnswer(String id, bool yes, [String note = '']) =>
      _send('POST', '/api/pos/order-desk/mine/$id/pack/answer', body: {'yes': yes, 'note': note});
  /// [courier] + [awb] (owner 2026-12-04): a delivery order sent by courier instead of a delivery person.
  Future<AskodoxJson> deskAdvance(String biz, String id, String stage,
          {String assignee = '', String assigneeUser = '', String courier = '', String awb = ''}) =>
      _send('POST', '${_b(biz)}/desk/orders/$id/advance', body: {
        'stage': stage,
        'assignee': assignee,
        'assignee_user': assigneeUser,
        if (courier.isNotEmpty) 'courier': courier,
        if (awb.isNotEmpty) 'awb': awb,
      });
  /// Owner 2026-12-12: the shop's one-tap correction "ఇంకా సిద్ధం కాలేదు" -- back to Preparing for [minutes] more.
  Future<AskodoxJson> deskNotReady(String biz, String id, {int minutes = 10}) =>
      _send('POST', '${_b(biz)}/desk/orders/$id/not-ready', body: {'minutes': minutes});
  /// The courier + AWB typed (or fixed) after the parcel left; a packed order goes out with it.
  Future<AskodoxJson> deskCourier(String biz, String id, String courier, String awb) =>
      _send('POST', '${_b(biz)}/desk/orders/$id/courier', body: {'courier': courier, 'awb': awb});
  Future<AskodoxJson> deskBill(String biz, String id, List<AskodoxJson> payments, {String? customerId, String payFull = ''}) =>
      _once('${_b(biz)}/desk/orders/$id/bill',
          {'payments': payments, 'customer_id': customerId, if (payFull.isNotEmpty) 'pay_full': payFull});
  Future<AskodoxJson> deskAssign(String biz, String id, String who, {String userId = ''}) =>
      _send('POST', '${_b(biz)}/desk/orders/$id/assign', body: {'assignee': who, 'assignee_user': userId});
  /// The staff an order can be assigned to ({id, label, role, you}).
  Future<List<AskodoxJson>> deskPeople(String biz) async => askodoxPosList((await _send('GET', '${_b(biz)}/desk/people'))['people']);
  /// Who is told about each step + auto-confirm (owner only).
  Future<AskodoxJson> deskSettings(String biz) => _send('GET', '${_b(biz)}/desk/settings');
  Future<AskodoxJson> deskSettingsSave(String biz, {Map<String, List<String>>? routing, bool? autoConfirm}) =>
      _send('PUT', '${_b(biz)}/desk/settings', body: {if (routing != null) 'routing': routing, if (autoConfirm != null) 'auto_confirm': autoConfirm});
  /// Today / week / month sales from the shop's own bills.
  Future<AskodoxJson> shopSales(String biz, {String period = 'day', String date = ''}) =>
      _send('GET', '${_b(biz)}/sales', query: {'period': period, if (date.isNotEmpty) 'date': date});
  Future<AskodoxJson> deskCounterAssist(String biz, String text, List<AskodoxJson> cart, {bool te = true}) =>
      _send('POST', '${_b(biz)}/desk/assist', body: {'text': text, 'cart': cart, 'te': te});
  Future<AskodoxJson> deskMenu(String biz) => _send('GET', '${_b(biz)}/desk/menu');
  /// Owner 2026-12-20 ("2 ఛాయ్" = Tea): what the said words mean on THIS shop's menu (ids only from the menu).
  Future<AskodoxJson> itemNameMeaning(String biz, List<String> phrases) =>
      _send('POST', '${_b(biz)}/names/meaning', body: {'phrases': phrases});
  /// The shop's own way of saying an item, learned from the person's pick (next time it is found at once).
  Future<AskodoxJson> itemNameLearn(String biz, String said, String productId) =>
      _send('POST', '${_b(biz)}/names/learn', body: {'said': said, 'product_id': productId});
  Future<AskodoxJson> deskMenuParse(String biz, String text) => _send('POST', '${_b(biz)}/desk/menu/parse', body: {'text': text});
  /// Menu photo(s) -> a PREVIEW (items + printed prices, nothing saved). [images]: {data: base64, mime}.
  /// Reading takes the AI 10-40 s, so this call waits 90 s (owner 2026-11-16: at 20 s the phone gave up while the
  /// server had read the menu, and showed "No internet").
  Future<AskodoxJson> deskMenuPhoto(String biz, List<AskodoxJson> images) =>
      _send('POST', '${_b(biz)}/desk/menu/photo', body: {'images': images}, timeout: const Duration(seconds: 90));
  /// A shelf / counter photo -> every pack on it as a PREVIEW, each with its own cut-out photo (`photo_b64`), brand,
  /// pack and the printed MRP (owner 2026-11-24: items come in by themselves).
  Future<AskodoxJson> deskMenuShelf(String biz, List<AskodoxJson> images) =>
      _send('POST', '${_b(biz)}/desk/menu/shelf', body: {'images': images}, timeout: const Duration(seconds: 90));
  /// Owner 2026-12-04: ONE shop video -> every product in it as a PREVIEW (own photo, variant,
  /// condition in `pack`, the price shown / said, else empty) + `shop` {name, phone, area, offers} the video shows.
  /// Frames + the sound are read on the server (up to 3 minutes), so this waits up to 4 minutes.
  Future<AskodoxJson> deskMenuVideo(String biz, AskodoxUpload video) => _sendVideo(
      '${_b(biz)}/desk/menu/video/file', '${_b(biz)}/desk/menu/video', video, const Duration(seconds: 240));
  /// An item turned by the finger (owner 2026-12-31, turn_view.py): the view that stands on it, '' = none.
  Future<String> itemTurn(String biz, String id) async => '${(await _send('GET', '${_b(biz)}/products/$id/turn'))['turn'] ?? ''}';
  /// A video round the item -> `{turn, closed, problem}`: only a draft until [itemTurnKeep].
  Future<AskodoxJson> itemTurnMake(String biz, String id, AskodoxUpload video) async {
    final path = '${_b(biz)}/products/$id/turn';
    if (authToken == null) throw const AskodoxPosException('sign_in');
    final result = await askodoxSendFileOr<Object?>(_client, path,
        file: video,
        fields: {'mime': video.mime},
        options: _opts(const {}, const Duration(seconds: 240)),
        old: () async => const ApiError<Object?>(ApiFailure(ApiFailureType.notFound, message: 'Not Found', statusCode: 404)));
    if (result is ApiError<Object?>) _fail(result);
    return askodoxPosMap((result as ApiSuccess<Object?>).data);
  }
  Future<AskodoxJson> itemTurnKeep(String biz, String id, String turn) => _send('POST', '${_b(biz)}/products/$id/turn/$turn/keep');
  Future<AskodoxJson> itemTurnDrop(String biz, String id, String turn) => _send('DELETE', '${_b(biz)}/products/$id/turn/$turn');
  /// What the seller SAID in the shop video, as buyer question + his answer, saved after his one yes.
  Future<AskodoxJson> deskMenuVideoQa(String biz, List<AskodoxJson> qa) =>
      _send('POST', '${_b(biz)}/desk/menu/video/qa', body: {'qa': qa});
  /// Owner 2026-12-04: the shop's OWN website link -> every item on it as a PREVIEW + {how, site, verified, verify_code,
  /// blocked}. Several pages are read, so this waits up to 3 minutes.
  Future<AskodoxJson> deskMenuSite(String biz, String url) =>
      _send('POST', '${_b(biz)}/desk/menu/site', body: {'url': url}, timeout: const Duration(seconds: 180));
  /// Saves website items (only for a verified own website); the site is then read again every day.
  Future<AskodoxJson> deskMenuSiteImport(String biz, List<AskodoxJson> items, {int rateBp = 0}) =>
      _send('POST', '${_b(biz)}/desk/menu/site/import', body: {'items': items, 'rate_bp': rateBp});
  /// A scanned barcode -> {found, item: {name, brand, pack, mrp_paise, photo, source, credit}} (never a selling price).
  Future<AskodoxJson> barcodeLookup(String biz, String barcode) =>
      _send('GET', '${_b(biz)}/barcode-lookup', query: {'barcode': barcode});
  /// A shared pack photo by its ref (`p:<id>` / `m:<barcode>`): `{image_base64, mime}`.
  Future<AskodoxJson> masterPhoto(String ref) => _send('GET', '/api/pos/product-master/photo', query: {'ref': ref});
  Future<AskodoxJson> deskMenuImport(String biz, List<AskodoxJson> items, {int rateBp = 0}) =>
      _send('POST', '${_b(biz)}/desk/menu/import', body: {'items': items, 'rate_bp': rateBp});
  // ---- "Do it with the camera" (owner 2026-12-11): show a product / bill / return / video, ASKODOX does that page's
  // work after the person's yes. Server: backend/app/api/routes/camera_work.py.
  Future<AskodoxJson> cameraWorkKinds(String biz, {bool te = true}) =>
      _send('GET', '${_b(biz)}/camera-work/kinds', query: {'lang': te ? 'te' : 'en'});
  /// Photo(s) {data, mime} -> what it is + that page's PREVIEW (nothing saved). [hint] = the chip "this is a ...".
  Future<AskodoxJson> cameraWorkRead(String biz, List<AskodoxJson> images, {String hint = ''}) =>
      _send('POST', '${_b(biz)}/camera-work/read', body: {'images': images, 'hint': hint},
          timeout: const Duration(seconds: 120));
  /// One customer's goods in front of the camera -> this shop's items + counts for the bill page (nothing saved).
  Future<AskodoxJson> cameraWorkGoods(String biz, List<AskodoxJson> images) =>
      _send('POST', '${_b(biz)}/camera-work/goods', body: {'images': images}, timeout: const Duration(seconds: 60));
  Future<AskodoxJson> cameraWorkSale(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/camera-work/sale', body: body);
  Future<AskodoxJson> cameraWorkReturn(String biz, AskodoxJson body) =>
      _send('POST', '${_b(biz)}/camera-work/return', body: body);
  Future<AskodoxJson> cameraWorkReturnPreview(String biz, String invoiceId) =>
      _send('POST', '${_b(biz)}/camera-work/return/preview', body: {'invoice_id': invoiceId});
  /// The video's scenes -> one vertical video (with the items read out when `voice`). Made on the server: up to 3 min.
  Future<AskodoxJson> cameraWorkReel(String biz, AskodoxJson body) =>
      _send('POST', '${_b(biz)}/camera-work/reel', body: body, timeout: const Duration(seconds: 180));
  String cameraWorkReelPath(String biz, String token) => '${_b(biz)}/camera-work/reel/$token';
  Future<List<AskodoxJson>> cameraWorkLog(String biz) async =>
      askodoxPosList((await _send('GET', '${_b(biz)}/camera-work/log'))['log']);
  Future<AskodoxJson> deskAvailability(String biz, String product, bool available) =>
      _send('POST', '${_b(biz)}/desk/menu/$product/availability', body: {'available': available});
  Future<AskodoxJson> deskTodayOnly(String biz, String product, bool todayOnly) =>
      _send('POST', '${_b(biz)}/desk/menu/$product/today-only', body: {'today_only': todayOnly});
  Future<AskodoxJson> deskQr(String biz) => _send('GET', '${_b(biz)}/desk/qr');
  /// Speak-to-fill: the words said + the page's boxes -> {values: {key: value}} (nothing invented; server checks types).
  /// [want] 'fill' = the person tapped "fill it for me" (owner 2026-12-08): the server fills empty boxes from the
  /// person's own records and offers `guesses` for the rest.
  Future<AskodoxJson> formFill(List<AskodoxJson> fields, String text, {String locale = 'te', String want = ''}) =>
      _send('POST', '/api/pos/form-fill',
          body: {'fields': fields, 'text': text, 'locale': locale, if (want.isNotEmpty) 'want': want});
  /// The calculator bill as a REAL bill (items, GST only for a registered shop, advance, pending on the customer).
  Future<AskodoxJson> quickBill(String biz, AskodoxJson body) => _made(biz, _once('${_b(biz)}/quick-bill', body));
  // ---- Bills after the counter (pos_bills.py): send to the customer's number, settle later, history, customer inbox.
  /// -> {channel: askodox | whatsapp, text, url, whatsapp_to}. ASKODOX users get it in "My bills"; others on WhatsApp.
  Future<AskodoxJson> billSend(String biz, String invoiceId, String phone) =>
      _send('POST', '${_b(biz)}/bills/$invoiceId/send', body: {'phone': phone});
  /// [amountPaise] 0 = the whole balance of this bill; more than 0 = part of it (the dues steps split one payment
  /// over a person's bills, oldest first).
  /// [txn] '' = the same id for the same money until an answer came.
  Future<AskodoxJson> billSettle(String biz, String invoiceId, String pay, String txn, {int amountPaise = 0}) =>
      _once('${_b(biz)}/bills/$invoiceId/settle',
          {'pay': pay, 'client_txn_id': txn, if (amountPaise > 0) 'amount_paise': amountPaise});
  /// Main chat bill by item numbers (owner 2026-11-19): {card, reply}; card null = not a number bill / not a seller.
  Future<AskodoxJson> chatBill(String text, {required bool te}) =>
      _send('POST', '/api/pos/chat-bill', body: {'text': text, 'te': te});
  /// Main chat sums / spoken bills (owner 2026-11-30): {reply, card, pending}; card null + no reply = ordinary talk.
  /// [asked] = the chat's own question is open: only a sum / bill said as such is one.
  Future<AskodoxJson> calcBill(String text, {required bool te, bool asked = false}) =>
      _send('POST', '/api/pos/calc-bill', body: {'text': text, 'te': te, 'asked': asked});

  /// The calc bill card's Save / Don't save (owner 2026-12-03: nothing is saved without the person's yes).
  Future<AskodoxJson> calcBillConfirm(String id, {required bool save, required bool te}) =>
      _send('POST', '/api/pos/calc-bill/confirm', body: {'id': id, 'save': save, 'te': te});
  /// The person's saved chat measures -> the recipe of the same-named item in their shops (stock comes down per bill).
  Future<AskodoxJson> recipeFromChat(String name) => _send('POST', '/api/pos/recipes/from-chat', body: {'name': name});
  /// Ride / parcel fare ESTIMATE (owner 2026-12-01): 3 prices + the minimum per vehicle, never a booking.
  /// lat / lng = where the phone is now: the server counts the rush there only when no other pickup was named.
  Future<AskodoxJson> fareEstimate(String text, {required bool te, double? km, double? lat, double? lng}) =>
      _send('POST', '/api/mobility/estimate', body: {
        'text': text,
        'te': te,
        if (km != null) 'km': km,
        if (lat != null && lng != null) 'latitude': lat,
        if (lat != null && lng != null) 'longitude': lng,
      });

  // ---- Recharge & bills done by nearby shops (routes/assisted_services.py, owner 2026-12-04): ASKODOX never holds
  // money -- the user pays the SHOP's own UPI. Flag `services.assisted` OFF = only the owner / shops / distributors.
  Future<AskodoxJson> serviceStatus({required bool te}) =>
      _send('GET', '/api/services/status', query: {'locale': te ? 'te' : 'en'});

  /// One step of the user's request (start | number | operator | plan | amount | send | paid | not_received | got_it
  /// | cancel | card | reminder | rate | proof): {reply, card}.
  Future<AskodoxJson> serviceFlow(String action,
          {String requestId = '', Map<String, Object?> data = const {}, required bool te}) =>
      _send('POST', '/api/services/flow',
          body: {'action': action, if (requestId.isNotEmpty) 'request_id': requestId, ...data, 'locale': te ? 'te' : 'en'});

  Future<AskodoxJson> serviceCompare(String requestId, {required bool te}) =>
      _send('POST', '/api/services/requests/$requestId/compare', query: {'locale': te ? 'te' : 'en'});

  Future<AskodoxJson> serviceShopInbox({required bool te}) =>
      _send('GET', '/api/services/shop', query: {'locale': te ? 'te' : 'en'});

  /// accept | money | done | cannot | proof (image = base64 picture)
  Future<AskodoxJson> serviceShopAction(String requestId, String action,
          {String txnId = '', bool refunded = false, String image = '', required bool te}) =>
      _send('POST', '/api/services/shop/requests/$requestId/$action', body: {
        'txn_id': txnId,
        'refunded': refunded,
        if (image.isNotEmpty) 'image': image,
        'locale': te ? 'te' : 'en',
      });

  Future<AskodoxJson> serviceShopSettings(String shopId, Map<String, Object?> data) =>
      _send('PUT', '/api/services/shop/$shopId', body: data);

  Future<AskodoxJson> serviceShopSummary(String shopId) => _send('GET', '/api/services/shop/$shopId/summary');

  /// The shop's OWN staff who do the recharges (owner 2026-12-04): add by phone, remove, and each one's duty switch.
  Future<AskodoxJson> serviceAddWorker(String shopId, String name, String phone) =>
      _send('POST', '/api/services/shop/$shopId/workers', body: {'name': name, 'phone': phone});

  Future<AskodoxJson> serviceRemoveWorker(String shopId, String workerId) =>
      _send('DELETE', '/api/services/shop/$shopId/workers/$workerId');

  Future<AskodoxJson> serviceSetDuty(bool on) => _send('PUT', '/api/services/worker/duty', body: {'on': on});

  // ---- Auto delivery & rides in the chat (routes/dispatch.py, owner 2026-12-01): ONE dispatcher for every category.
  /// Find a person NOW (from the fare card or any delivery ask): the live trip card back, or the honest "nobody" card.
  Future<AskodoxJson> dispatchRequest({
    String kind = '',
    String vehicle = '',
    required AskodoxJson pickup,
    required AskodoxJson drop,
    String item = '',
    required bool te,
  }) =>  // once: tapped again after a lost answer, two delivery people were called for one parcel
      _once('/api/dispatch/request', query: {'te': '$te'}, {
        if (kind.isNotEmpty) 'kind': kind,
        if (vehicle.isNotEmpty) 'vehicle': vehicle,
        'pickup': pickup,
        'drop': drop,
        if (item.isNotEmpty) 'item': item,
        'te': te,
      });
  /// The Home strip: my live trip (pill), offers waiting for me (both engines) and the trips I am driving.
  Future<AskodoxJson> dispatchMe({required bool te}) =>
      _send('GET', '/api/dispatch/me', query: {'te': '$te'}, timeout: const Duration(seconds: 12));
  Future<AskodoxJson> dispatchTrip(String jobId, {required bool te}) =>
      _send('GET', '/api/dispatch/trips/$jobId', query: {'te': '$te'}, timeout: const Duration(seconds: 12));
  Future<AskodoxJson> dispatchChoose(String jobId, String partnerId, {required bool te}) =>
      _send('POST', '/api/dispatch/trips/$jobId/choose', query: {'te': '$te'}, body: {'partner_id': partnerId});
  /// acceptFee false = "tell me first": a late cancel answers 409 `fee` with the amount; true = cancel and owe it.
  Future<AskodoxJson> dispatchCancel(String jobId, {required bool te, String reason = '', bool acceptFee = false, String why = ''}) =>
      _send('POST', '/api/dispatch/trips/$jobId/cancel', query: {'te': '$te'},
          body: {'reason': reason, 'accept_fee': acceptFee, if (why.isNotEmpty) 'why': why});
  /// Rides safety (owner 2026-12-22): SOS (staff told, share text back), share my ride, the ride check answer,
  /// the partner's stars for the customer.
  Future<AskodoxJson> dispatchSos(String jobId) => _send('POST', '/api/dispatch/trips/network/$jobId/sos');
  Future<AskodoxJson> dispatchShare(String jobId) => _send('POST', '/api/dispatch/trips/network/$jobId/share');
  Future<AskodoxJson> dispatchStopShare(String jobId) => _send('DELETE', '/api/dispatch/trips/network/$jobId/share');
  /// "Not needed" under the offer to send this ride home: not asked again on this ride.
  Future<AskodoxJson> dispatchNoShare(String jobId, {required bool te}) =>
      _send('POST', '/api/dispatch/trips/network/$jobId/share/no', query: {'te': '$te'});
  /// "Did you get down?": out | in.
  Future<AskodoxJson> dispatchEnded(String jobId, String answer, {required bool te}) =>
      _send('POST', '/api/dispatch/trips/network/$jobId/ended', query: {'te': '$te'}, body: {'answer': answer});
  Future<AskodoxJson> dispatchCheck(String jobId, String answer) =>
      _send('POST', '/api/dispatch/trips/network/$jobId/check', body: {'answer': answer});
  Future<AskodoxJson> dispatchRateCustomer(String jobId, int stars, {String reason = ''}) =>
      _send('POST', '/api/dispatch/trips/network/$jobId/rate-customer',
          body: {'stars': stars, if (reason.isNotEmpty) 'reason': reason});
  /// The partner backs out before pickup (no fee to anyone; the others are asked again).
  Future<AskodoxJson> dispatchRelease(String jobId, {required bool te}) =>
      _send('POST', '/api/dispatch/trips/network/$jobId/release', query: {'te': '$te'}, body: {'reason': ''});
  /// The partner waited at the pickup and the customer never came.
  Future<AskodoxJson> dispatchNoShow(String jobId) => _send('POST', '/api/dispatch/trips/network/$jobId/no-show');
  /// The partner: the customer paid the cancel fee (paid) or let it go (waived).
  Future<AskodoxJson> dispatchSettleFee(String feeId, String state) =>
      _send('POST', '/api/dispatch/fees/$feeId', body: {'state': state});
  Future<AskodoxJson> dispatchRate(String jobId, int stars, {String reason = ''}) =>
      _send('POST', '/api/dispatch/trips/$jobId/rate', body: {'stars': stars, if (reason.isNotEmpty) 'reason': reason});
  /// answer: accept | quote | decline (network); shop people: accept (= now) | 10 | 20 | 30 | decline.
  Future<AskodoxJson> dispatchAnswer(String engine, String jobId, String answer,
          {double? amount, String reason = '', required bool te}) =>
      _send('POST', '/api/dispatch/offers/$engine/$jobId/answer', query: {'te': '$te'}, body: {
        'answer': answer,
        if (amount != null) 'amount': amount,
        if (reason.isNotEmpty) 'reason': reason,
      });
  Future<AskodoxJson> dispatchLocation(String engine, String jobId, double lat, double lng, {bool mocked = false}) =>
      _send('POST', '/api/dispatch/trips/$engine/$jobId/location',
          body: {'latitude': lat, 'longitude': lng, if (mocked) 'mocked': true}, timeout: const Duration(seconds: 10));
  Future<AskodoxJson> dispatchStep(String engine, String jobId, String to,
          {String money = '', String code = '', String noCode = '', required bool te}) =>
      _send('POST', '/api/dispatch/trips/$engine/$jobId/step',
          query: {'te': '$te'}, body: {'to': to, 'money': money, 'code': code, 'no_code': noCode});
  Future<AskodoxJson> dispatchProof(String jobId, String step, {String otp = '', String photoB64 = '', required bool te}) =>
      _send('POST', '/api/dispatch/trips/network/$jobId/proof', query: {'te': '$te'}, body: {
        'step': step,
        if (otp.isNotEmpty) 'otp': otp,
        if (photoB64.isNotEmpty) 'photo_b64': photoB64,
      });
  Future<AskodoxJson> dispatchConsent({bool agree = true}) =>
      _send(agree ? 'POST' : 'DELETE', '/api/dispatch/consent');
  Future<AskodoxJson> dispatchJoinInvite({required bool te, bool after = false}) =>
      _send('GET', '/api/dispatch/join-invite', query: {'te': '$te', 'after': '$after'});
  Future<AskodoxJson> dispatchOutsideTap(String app, {String kind = '', String area = ''}) =>
      _send('POST', '/api/dispatch/outside/tap', body: {'app': app, 'kind': kind, 'area': area.isEmpty ? 'unknown' : area});
  /// Join as a driver / delivery partner from the chat card (the location agreement is part of joining).
  Future<AskodoxJson> partnerMine() => _send('GET', '/api/delivery/partners/me');
  Future<AskodoxJson> partnerAgain(AskodoxJson body) => _send('PATCH', '/api/delivery/partners/me', body: body);
  Future<AskodoxJson> partnerApply(AskodoxJson body) => _send('POST', '/api/delivery/partners/apply', body: body);
  /// Owner's order rule said in the chat ("no orders after 10 pm") -> his shop's auto-accept rules.
  /// `dryRun` (owner 2026-12-11): read the rule and say what would change, save nothing -- the owner's yes saves it.
  Future<AskodoxJson> sayOrderRule(String text, {String businessId = '', required bool te, bool dryRun = false}) =>
      _send('POST', '/api/pos/me/order-rules/say',
          body: {'text': text, 'business_id': businessId, 'te': te, if (dryRun) 'dry_run': true});
  Future<AskodoxJson> overrideDeskOrder(String biz, String orderId, String action, {String reason = ''}) =>
      _send('POST', '${_b(biz)}/desk/orders/$orderId/override', body: {'action': action, 'reason': reason});
  /// The phone printed this bill (owner 2026-11-19: history flags bills never printed).
  Future<AskodoxJson> billPrinted(String biz, String invoiceId) => _send('POST', '${_b(biz)}/bills/$invoiceId/printed');

  /// [sums] = also the sums over EVERY bill that fits (`sums`), not only over the 300 in the answer.
  Future<AskodoxJson> billHistory(String biz,
          {String from = '', String to = '', bool due = false, String q = '', String customer = '', bool sums = false}) =>
      _bills(biz, from: from, to: to, due: due, q: q, customer: customer, sums: sums);

  /// The bills after [before], the last one on the page (the answer before said `more`): a bill made meanwhile moves nothing. [skip] =
  /// how many the page has, for a server that does not know `before`. One that knows neither gives the first ones again: then neither
  /// `before` nor `skipped` is in the answer.
  Future<AskodoxJson> olderBills(String biz,
          {required int skip, String before = '', String from = '', String to = '', bool due = false, String q = '', bool sums = false}) =>
      _bills(biz, from: from, to: to, due: due, q: q, skip: skip, before: before, sums: sums);

  Future<AskodoxJson> _bills(String biz,
          {String from = '', String to = '', bool due = false, String q = '', String customer = '', int skip = 0, String before = '', bool sums = false}) =>
      _send('GET', '${_b(biz)}/bills', query: {
        if (skip > 0) 'skip': skip,
        if (before.isNotEmpty) 'before': before,
        if (sums) 'sums': 'true',
        'date_from': from,
        'date_to': to,
        'due': due ? 'true' : 'false',
        'q': q,
        if (customer.isNotEmpty) 'customer': customer,
      });
  /// Returns at any hour (owner 2026-12-05): customer side + shop side.
  Future<AskodoxJson> myReturns() => _send('GET', '/api/me/returns');
  Future<AskodoxJson> returnOptions(String invoiceId) => _send('GET', '/api/me/returns/options/$invoiceId');
  Future<AskodoxJson> askReturn(AskodoxJson body) =>
      _send('POST', '/api/me/returns', body: body, timeout: const Duration(seconds: 60));
  /// One return photo the customer sent ({image_base64, mime}); shop people with the return permission only.
  Future<AskodoxJson> shopReturnPhoto(String id, String rid, String pid) =>
      _send('GET', '${_b(id)}/returns/$rid/photo/$pid');
  Future<AskodoxJson> cancelReturn(String id) => _send('POST', '/api/me/returns/$id/cancel');
  Future<AskodoxJson> shopReturns(String id) => _send('GET', '${_b(id)}/returns');
  Future<AskodoxJson> shopReturnDecide(String id, String rid, bool yes, [String reason = '']) =>
      _send('POST', '${_b(id)}/returns/$rid/decide', body: {'yes': yes, 'reason': reason});
  Future<AskodoxJson> shopReturnPickup(String id, String rid) => _send('POST', '${_b(id)}/returns/$rid/pickup');
  Future<AskodoxJson> shopReturnReceived(String id, String rid, String method) =>
      _send('POST', '${_b(id)}/returns/$rid/received', body: {'method': method, 'restock': true});
  Future<AskodoxJson> shopReturnRulesSay(String id, String text) =>
      _send('POST', '${_b(id)}/return-rules/say', body: {'text': text});
  Future<List<AskodoxJson>> myBills() async => askodoxPosList((await _send('GET', '/api/pos/me/bills'))['bills']);
  /// The person's own papers to show (OP slip, ticket, bill): backend kept_papers.py.
  Future<List<AskodoxJson>> myPapers() async => askodoxPosList((await _send('GET', '/api/me/kept-papers'))['papers']);
  Future<AskodoxJson> myBillPaid(String token, String app) =>
      _send('POST', '/api/pos/me/bills/$token/paid', body: {'app': app});
  /// "I will pay on (date)" for a pending bill: the shop is told, reminders wait until then.
  // ---- Baaki reminders (pos_dues_followup.py): 3 days before the pay date .. the date, WhatsApp text ready.
  Future<AskodoxJson> dueReminders(String id) => _send('GET', '${_b(id)}/dues/reminders');
  /// The shop owner's switch: ASKODOX sends the day's baaki reminders on WhatsApp by itself (owner 2026-11-25).
  Future<AskodoxJson> setDueAuto(String id, bool on) => _send('PUT', '${_b(id)}/dues/auto', body: {'on': on});
  Future<AskodoxJson> setDueDate(String id, String invoiceId, String date) =>
      _send('PUT', '${_b(id)}/dues/$invoiceId/date', body: {'date': date});
  Future<AskodoxJson> markDueReminded(String id, String invoiceId) => _send('POST', '${_b(id)}/dues/$invoiceId/sent');

  /// Owner 2026-12-02: the baaki reminder as a free ASKODOX call (customer on ASKODOX only).
  Future<AskodoxJson> callDueCustomer(String id, String invoiceId) => _send('POST', '${_b(id)}/dues/$invoiceId/call');
  Future<AskodoxJson> myBillPromise(String token, String date) =>
      _send('POST', '/api/pos/me/bills/$token/promise', body: {'date': date});
  Future<AskodoxJson> renameBusiness(String id, String name) => _send('PATCH', _b(id), body: {'name': name});
  /// The shop's own name / phone / address (owner 2026-12-04: filled from what the shop video showed, after one yes).
  Future<AskodoxJson> updateBusinessDetails(String id, {String? name, String? phone, String? address}) =>
      _send('PATCH', _b(id), body: {
        if (name != null) 'name': name,
        if (phone != null) 'phone': phone,
        if (address != null) 'address': address,
      });
  // Shop follows: any signed-in person, shop owners included (backend: routes/shop_follows.py).
  Future<AskodoxJson> shopState(String id) => _send('GET', '/api/shops/$id');
  // ratings, reviews, shop page, welcome (owner 2026-11-17)
  Future<AskodoxJson> shopPage(String id) => _send('GET', '/api/pos/shops/$id/page');
  Future<AskodoxJson> writeReview(String id, int stars, String text, List<AskodoxJson> photos) =>
      _send('POST', '/api/pos/shops/$id/review', body: {'stars': stars, 'text': text, 'photos': photos});
  Future<AskodoxJson> deleteReview(String id) => _send('DELETE', '/api/pos/shops/$id/review');
  Future<AskodoxJson> replyReview(String id, String reviewId, String text) =>
      _send('POST', '/api/pos/shops/$id/reviews/$reviewId/reply', body: {'text': text});
  Future<AskodoxJson> reportReview(String reviewId) => _send('POST', '/api/pos/shops/reviews/$reviewId/report');
  Future<AskodoxJson> rateAsk(String orderId) => _send('GET', '/api/pos/order-desk/mine/$orderId/rate');
  Future<AskodoxJson> rate(String orderId, {int? shop, Map<String, int> items = const {}, bool later = false}) =>
      _send('POST', '/api/pos/order-desk/mine/$orderId/rate',
          body: {if (shop != null) 'shop': shop, 'items': items, 'later': later});
  Future<AskodoxJson> welcomeSettings(String biz) => _send('GET', '${_b(biz)}/welcome');
  Future<AskodoxJson> saveWelcome(String biz, AskodoxJson body) => _send('PUT', '${_b(biz)}/welcome', body: body);
  // 193 items took longer than the old 20 s (owner 2026-11-18 "no internet"): the server now reads parts at once.
  Future<AskodoxJson> menuSort(String biz) =>
      _send('POST', '${_b(biz)}/desk/menu/sort', timeout: const Duration(seconds: 150));
  /// Owner 2026-11-23: the reading runs on the server in the background ([menuSortState] polls it; a notification
  /// says when it is ready), so the owner may leave the page.
  Future<AskodoxJson> menuSortStart(String biz, {String lang = 'te'}) =>
      _send('POST', '${_b(biz)}/desk/menu/sort', query: {'background': 1, 'lang': lang});
  Future<AskodoxJson> menuSortState(String biz) => _send('GET', '${_b(biz)}/desk/menu/sort');
  /// Today's numbers for the business hub and its 6 group pages.
  Future<AskodoxJson> hub(String biz) => _send('GET', '${_b(biz)}/hub');
  /// This month's sales by day + last month's total (today board, owner 2026-12-19). Reports people only.
  Future<AskodoxJson> hubMonth(String biz) => _send('GET', '${_b(biz)}/hub/month');
  /// The ASK bar: one sentence -> {reply, open?, confirm?}. A change runs only through [askConfirm].
  Future<AskodoxJson> ask(String biz, String text, {String page = 'hub', String lang = 'te'}) =>
      _send('POST', '${_b(biz)}/ask', body: {'text': text, 'page': page, 'lang': lang}, timeout: const Duration(seconds: 40));
  Future<AskodoxJson> askConfirm(String biz, AskodoxJson change) => _send('POST', '${_b(biz)}/ask/confirm', body: change);
  // Cashbook (money in from bills is read, not typed) + dues grouped by person.
  Future<AskodoxJson> cashbook(String biz, {String month = ''}) =>
      _send('GET', '${_b(biz)}/cashbook', query: {'month': month});
  Future<AskodoxJson> cashbookAdd(String biz, AskodoxJson entry) => _once('${_b(biz)}/cashbook', entry);
  Future<AskodoxJson> cashbookRemove(String biz, String entryId, {bool undo = false}) =>
      _send('DELETE', '${_b(biz)}/cashbook/$entryId', query: {'undo': undo ? 'true' : 'false'});
  Future<AskodoxJson> dues(String biz) => _send('GET', '${_b(biz)}/dues');
  // Staff attendance, salary, tasks (pos_attendance.py). A staff ref = the last 4 digits of their number.
  Future<AskodoxJson> attendanceToday(String biz) => _send('GET', '${_b(biz)}/attendance/today');
  Future<AskodoxJson> attendanceCheck(String biz, AskodoxJson body) =>
      _send('POST', '${_b(biz)}/attendance/check', body: body, timeout: const Duration(seconds: 40));
  Future<AskodoxJson> attendanceMark(String biz, String ref, String date, String status, {int otMin = 0}) =>
      _send('POST', '${_b(biz)}/attendance/mark', body: {'ref': ref, 'date': date, 'status': status, 'ot_min': otMin});
  Future<AskodoxJson> attendanceSettings(String biz) => _send('GET', '${_b(biz)}/attendance/settings');
  Future<AskodoxJson> saveAttendanceSettings(String biz, AskodoxJson body) =>
      _send('PUT', '${_b(biz)}/attendance/settings', body: body);
  Future<AskodoxJson> attendanceMonth(String biz, {String ref = '', String month = ''}) =>
      _send('GET', '${_b(biz)}/attendance/month', query: {'ref': ref, 'month': month});
  Future<AskodoxJson> attendancePhoto(String biz, String attendanceId) =>
      _send('GET', '${_b(biz)}/attendance/photo/$attendanceId');
  Future<AskodoxJson> staffPay(String biz, String ref, AskodoxJson body) => _send('PUT', '${_b(biz)}/staff/$ref/pay', body: body);
  Future<AskodoxJson> staffAdvance(String biz, String ref, int paise, {String note = ''}) =>
      _once('${_b(biz)}/staff/$ref/advance', {'amount_paise': paise, 'note': note});
  /// Extra money for this month (festival bonus ...): added to the salary worked out for the month.
  Future<AskodoxJson> staffBonus(String biz, String ref, int paise, {String note = ''}) =>
      _once('${_b(biz)}/staff/$ref/bonus', {'amount_paise': paise, 'note': note});
  Future<List<AskodoxJson>> shopHolidays(String biz) async =>
      askodoxPosList((await _send('GET', '${_b(biz)}/attendance/holidays'))['holidays']);
  Future<List<AskodoxJson>> setShopHoliday(String biz, String date, {String name = '', bool remove = false}) async =>
      askodoxPosList((await _send('POST', '${_b(biz)}/attendance/holidays', body: {'date': date, 'name': name, 'remove': remove}))['holidays']);
  Future<AskodoxJson> reportDay(String biz, {String date = ''}) =>
      _send('GET', '${_b(biz)}/reports/day', query: {'date': date});
  Future<AskodoxJson> reportRange(String biz, {int days = 7}) =>
      _send('GET', '${_b(biz)}/reports/range', query: {'days': '$days'});
  Future<AskodoxJson> reportSettings(String biz) => _send('GET', '${_b(biz)}/reports/settings');
  Future<AskodoxJson> saveReportSettings(String biz, AskodoxJson body) =>
      _send('PUT', '${_b(biz)}/reports/settings', body: body);
  Future<AskodoxJson> teamSalary(String biz, {String month = ''}) => _send('GET', '${_b(biz)}/salary', query: {'month': month});
  Future<AskodoxJson> salaryPaid(String biz, String ref, String month) =>
      _send('POST', '${_b(biz)}/staff/$ref/salary/$month/paid');
  Future<AskodoxJson> tasks(String biz) => _send('GET', '${_b(biz)}/tasks');
  /// One-tap chips learned from the tasks given most often (owner 2026-11-24).
  Future<List<AskodoxJson>> taskChips(String biz) async => [
        for (final chip in askodoxPosList((await _send('GET', '${_b(biz)}/tasks/chips'))['chips']))
          {...chip, if (chip['title'] is String) 'title': askodoxFirstChip('${chip['title']}')},
      ];
  Future<AskodoxJson> setTaskChip(String biz, String title, String state) =>
      _send('PUT', '${_b(biz)}/tasks/chips', body: {'title': title, 'state': state});
  Future<AskodoxJson> taskAdd(String biz, String title, String ref, {String dueAt = ''}) =>
      _send('POST', '${_b(biz)}/tasks', body: {'title': title, 'ref': ref, 'due_at': dueAt});
  Future<AskodoxJson> taskDone(String biz, String taskId, {bool undo = false}) =>
      _send('POST', '${_b(biz)}/tasks/$taskId/done', query: {'undo': undo ? 'true' : 'false'});
  Future<AskodoxJson> menuSortApply(String biz, List<AskodoxJson> items) =>
      _send('POST', '${_b(biz)}/desk/menu/sort/apply', body: {'items': items});
  Future<AskodoxJson> billPaper(String biz, String invoiceId) => _send('GET', '${_b(biz)}/bills/$invoiceId/paper');
  Future<AskodoxJson> followShop(String id) => _send('POST', '/api/shops/$id/follow');
  Future<AskodoxJson> unfollowShop(String id) => _send('DELETE', '/api/shops/$id/follow');
  Future<List<AskodoxJson>> myFollows() async => askodoxPosList((await _send('GET', '/api/me/follows'))['follows']);
  /// The owner's one picture a day (the phone draws the brand into it). [imageBase64] is a PNG.
  /// A try whose answer never came may be posted all the same: "already posted today" on the next try is then the
  /// answer that was lost, not a refusal.
  Future<AskodoxJson> createShopPost(String id, String caption, String imageBase64) async {
    try {
      final out = await _send('POST', '/api/shops/$id/posts', body: {'caption': caption, 'image_base64': imageBase64});
      _postUnanswered.remove(id);
      return out;
    } on AskodoxPosException catch (e) {
      if (e.kind == 'network') _postUnanswered.add(id);
      if (e.code == 'already_posted_today' && _postUnanswered.remove(id)) return const {'posted': true};
      rethrow;
    }
  }

  static final _postUnanswered = <String>{};
  /// Today's post ready to look at: {caption, image_base64, shop}. Nothing said = the poster just made, else a near day's
  /// wish or today's prices; [again] = the same words in another design. Posts nothing.
  Future<AskodoxJson> shopPostDraft(String id, {String say = '', String lang = 'te', bool again = false}) =>
      _send('POST', '/api/shops/$id/post-draft', body: {'say': say, 'lang': lang, 'again': again}, timeout: const Duration(seconds: 60));
  /// The shop's own details (owner only). The answer is the shop state with its `profile`.
  /// Ready-to-pick shop categories with sub-categories (en + te labels).
  Future<List<AskodoxJson>> shopCategories() async =>
      askodoxPosList((await _send('GET', '/api/shops/categories'))['categories']);
  Future<AskodoxJson> saveShopProfile(String id, AskodoxJson body) => _send('PUT', '/api/shops/$id/profile', body: body);
  /// Only where the shop stands on the map; every other detail stays (owner 2026-12-27).
  /// [byWork] = the phone found it where the bills are made; the answer says whether it was `taken`.
  Future<AskodoxJson> saveShopPin(String id, double lat, double lng, {String address = '', bool byWork = false}) =>
      _send('PUT', '/api/shops/$id/pin', body: {'lat': lat, 'lng': lng, 'address': address, if (byWork) 'by': 'work'});
  /// Off the map at once, and never put there by itself again.
  Future<AskodoxJson> removeShopPin(String id) => _send('DELETE', '/api/shops/$id/pin');
  // ---- way 8 (owner 2026-11-30): seats / tickets -- cinema screens, buses, event halls.
  Future<List<AskodoxJson>> seatUnits(String biz) async => askodoxPosList((await _send('GET', '${_b(biz)}/seat-units'))['units']);
  Future<AskodoxJson> saveSeatUnit(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/seat-units', body: body);
  Future<List<AskodoxJson>> seatShows(String biz) async => askodoxPosList((await _send('GET', '${_b(biz)}/shows'))['shows']);
  Future<AskodoxJson> addSeatShow(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/shows', body: body);
  Future<AskodoxJson> seatShow(String biz, String show) => _send('GET', '${_b(biz)}/shows/$show');
  Future<AskodoxJson> sellSeats(String biz, String show, List<String> seats, {String name = '', String phone = ''}) =>
      _send('POST', '${_b(biz)}/shows/$show/sell', body: {'seats': seats, 'name': name, 'phone': phone});
  Future<List<AskodoxJson>> publicShows(String biz) async =>
      askodoxPosList((await _send('GET', '/api/pos/shops/$biz/shows'))['shows']);
  Future<AskodoxJson> bookSeats(String biz, String show, List<String> seats) =>
      _send('POST', '/api/pos/shops/$biz/shows/$show/book', body: {'seats': seats});
  Future<List<AskodoxJson>> myTickets() async => askodoxPosList((await _send('GET', '/api/pos/me/tickets'))['tickets']);
  Future<AskodoxJson> cancelMyTicket(String id) => _send('POST', '/api/pos/me/tickets/$id/cancel');
  // Owner 2026-12-11 (BookMyShow kind of booking): gate QR check, repeat shows, cancel rule, shows near me.
  Future<AskodoxJson> gatePreview(String biz, String code) => _send('POST', '${_b(biz)}/gate/preview', body: {'code': code});
  Future<AskodoxJson> gateConfirm(String biz, String code, String answer) =>
      _send('POST', '${_b(biz)}/gate/confirm', body: {'code': code, 'answer': answer});
  Future<AskodoxJson> repeatShows(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/shows/repeat', body: body);
  Future<AskodoxJson> seatRules(String biz) => _send('GET', '${_b(biz)}/seat-rules');
  Future<AskodoxJson> saveSeatRules(String biz, int cancelHours) =>
      _send('POST', '${_b(biz)}/seat-rules', body: {'cancel_hours': cancelHours});
  Future<AskodoxJson> showsNear(double lat, double lng, {String q = '', String date = ''}) =>
      _send('GET', '/api/pos/shows/near', query: {'lat': '$lat', 'lng': '$lng', 'q': q, 'date': date});

  // ---- Business Kit ways 3-5 (owner 2026-11-24): bookings, job cards, monthly members.
  Future<List<AskodoxJson>> bookItems(String biz) async =>
      askodoxPosList((await _send('GET', '${_b(biz)}/book-items'))['items']);
  Future<AskodoxJson> saveBookItem(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/book-items', body: body);
  Future<AskodoxJson> shopBookings(String biz, {String day = ''}) =>
      _send('GET', '${_b(biz)}/bookings', query: {if (day.isNotEmpty) 'day': day});
  Future<AskodoxJson> addBooking(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/bookings', body: body);
  Future<AskodoxJson> bookingStatus(String biz, String booking, String status) =>
      _send('POST', '${_b(biz)}/bookings/$booking/status', body: {'status': status});
  Future<AskodoxJson> freeToBook(String biz, AskodoxJson query) =>
      _send('GET', '/api/pos/book/$biz/free', query: query);
  Future<AskodoxJson> book(String biz, AskodoxJson body) => _send('POST', '/api/pos/book/$biz', body: body);
  Future<List<AskodoxJson>> myBookings() async => askodoxPosList((await _send('GET', '/api/pos/me/bookings'))['bookings']);
  Future<AskodoxJson> cancelMyBooking(String id) => _send('POST', '/api/pos/me/bookings/$id/cancel');
  Future<AskodoxJson> shopJobs(String biz, {String status = 'open'}) =>
      _send('GET', '${_b(biz)}/jobs', query: {'status': status});
  Future<AskodoxJson> addJob(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/jobs', body: body);
  Future<AskodoxJson> updateJob(String biz, String job, AskodoxJson body) =>
      _send('PATCH', '${_b(biz)}/jobs/$job', body: body);
  Future<List<AskodoxJson>> myJobs() async => askodoxPosList((await _send('GET', '/api/pos/me/jobs'))['jobs']);

  // ---- Marketplace wave 2B (owner 2026-12-11): prescription -> nearby pharmacies, people's posts (used items, rent,
  // sale, vehicles), the shops directory (rx_orders.py, classifieds.py, shop_directory.py). No money moves here.
  Future<List<AskodoxJson>> rxPharmacies(double lat, double lng) async =>
      askodoxPosList((await _send('GET', '/api/pos/rx/pharmacies', query: {'lat': '$lat', 'lng': '$lng'}))['pharmacies']);
  Future<AskodoxJson> rxAsk(AskodoxJson body) => _send('POST', '/api/pos/me/rx', body: body, timeout: const Duration(seconds: 45));
  Future<List<AskodoxJson>> myRx() async => askodoxPosList((await _send('GET', '/api/pos/me/rx'))['requests']);
  Future<AskodoxJson> rxAnswer(String rid, AskodoxJson body) => _send('POST', '/api/pos/me/rx/$rid/answer', body: body);
  Future<AskodoxJson> myRxPhoto(String photo) => _send('GET', '/api/pos/me/rx-photos/$photo');
  Future<AskodoxJson> shopRx(String biz) => _send('GET', '${_b(biz)}/rx');
  Future<AskodoxJson> shopRxReply(String biz, String rid, AskodoxJson body) =>
      _send('POST', '${_b(biz)}/rx/$rid/reply', body: body);
  Future<AskodoxJson> shopRxPhoto(String biz, String photo) => _send('GET', '${_b(biz)}/rx-photos/$photo');
  Future<List<AskodoxJson>> postKinds() async => askodoxPosList((await _send('GET', '/api/posts/kinds'))['kinds']);
  Future<AskodoxJson> browsePosts(AskodoxJson query) => _send('GET', '/api/posts', query: query);
  Future<AskodoxJson> draftPost(AskodoxJson body) => _send('POST', '/api/posts', body: body, timeout: const Duration(seconds: 45));
  Future<List<AskodoxJson>> myPosts() async => askodoxPosList((await _send('GET', '/api/posts/mine'))['posts']);
  Future<AskodoxJson> onePost(String id, {AskodoxJson query = const {}}) => _send('GET', '/api/posts/$id', query: query);
  Future<AskodoxJson> editPost(String id, AskodoxJson body) => _send('PATCH', '/api/posts/$id', body: body);
  Future<AskodoxJson> answerPost(String id, String answer) => _send('POST', '/api/posts/$id/answer', body: {'answer': answer});
  Future<AskodoxJson> markPost(String id, String action) => _send('POST', '/api/posts/$id/mark', body: {'action': action});
  Future<AskodoxJson> postPhoto(String photo) => _send('GET', '/api/posts/photos/$photo');
  Future<AskodoxJson> postMessage(String id, String text, {String thread = ''}) =>
      _send('POST', '/api/posts/$id/messages', body: {'text': text, if (thread.isNotEmpty) 'thread_id': thread});
  Future<List<AskodoxJson>> postThreads(String id) async =>
      askodoxPosList((await _send('GET', '/api/posts/$id/threads'))['threads']);
  Future<AskodoxJson> postThread(String id, String thread) => _send('GET', '/api/posts/$id/threads/$thread');
  Future<AskodoxJson> askVisit(String id, String day, String part) =>
      _send('POST', '/api/posts/$id/visits', body: {'day': day, 'part': part});
  Future<AskodoxJson> answerVisit(String id, String visit, String answer) =>
      _send('POST', '/api/posts/$id/visits/$visit', body: {'answer': answer});
  Future<AskodoxJson> reportPost(String id, String reason) => _send('POST', '/api/posts/$id/report', body: {'reason': reason});
  Future<List<AskodoxJson>> directoryKinds() async =>
      askodoxPosList((await _send('GET', '/api/pos/directory/kinds'))['kinds']);
  Future<AskodoxJson> directory(AskodoxJson query) => _send('GET', '/api/pos/directory', query: query);

  // ---- Marketplace wave 2 (owner 2026-12-11): service orders on the job card, measurements, size charts, compare,
  // old-item exchange (service_orders.py, shop_extras.py). No money moves here.
  Future<List<AskodoxJson>> serviceKinds() async => askodoxPosList((await _send('GET', '/api/pos/service-kinds'))['kinds']);
  Future<AskodoxJson> askService(String biz, AskodoxJson body) =>
      _send('POST', '/api/pos/shops/$biz/service-requests', body: body);
  Future<List<AskodoxJson>> myServiceOrders() async =>
      askodoxPosList((await _send('GET', '/api/pos/me/service-orders'))['orders']);
  Future<AskodoxJson> answerService(String job, String answer) =>
      _send('POST', '/api/pos/me/service-orders/$job/answer', body: {'answer': answer});
  Future<AskodoxJson> myServicePhoto(String photo) => _send('GET', '/api/pos/me/service-photos/$photo');
  Future<AskodoxJson> shopJob(String biz, String job) => _send('GET', '${_b(biz)}/jobs/$job');
  Future<AskodoxJson> quoteJob(String biz, String job, AskodoxJson body) =>
      _send('POST', '${_b(biz)}/jobs/$job/quote', body: body);
  Future<AskodoxJson> jobPhoto(String biz, String job, String stage, String photo) =>
      _send('POST', '${_b(biz)}/jobs/$job/photos', body: {'stage': stage, 'photo': photo});
  Future<AskodoxJson> jobCount(String biz, String job, int count) =>
      _send('POST', '${_b(biz)}/jobs/$job/count', body: {'count': count});
  Future<AskodoxJson> shopServicePhoto(String biz, String photo) => _send('GET', '${_b(biz)}/service-photos/$photo');
  Future<List<AskodoxJson>> myMeasurements() async =>
      askodoxPosList((await _send('GET', '/api/pos/me/measurements'))['measurements']);
  Future<AskodoxJson> saveMeasurement(AskodoxJson body) => _send('POST', '/api/pos/me/measurements', body: body);
  Future<AskodoxJson> deleteMeasurement(String id) => _send('DELETE', '/api/pos/me/measurements/$id');
  Future<List<AskodoxJson>> sizeCharts(String biz) async =>
      askodoxPosList((await _send('GET', '${_b(biz)}/size-charts'))['charts']);
  Future<AskodoxJson> saveSizeChart(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/size-charts', body: body);
  Future<AskodoxJson> deleteSizeChart(String biz, String id) => _send('DELETE', '${_b(biz)}/size-charts/$id');
  Future<AskodoxJson> buyerSize(String biz, String product, {String measurementId = ''}) =>
      _send('GET', '/api/pos/shops/$biz/products/$product/size',
          query: {if (measurementId.isNotEmpty) 'measurement_id': measurementId});
  Future<AskodoxJson> compareItems(String biz, List<String> ids) =>
      _send('POST', '/api/pos/shops/$biz/compare', body: {'product_ids': ids});
  Future<AskodoxJson> exchangeQuestions() => _send('GET', '/api/pos/exchange-questions');
  Future<AskodoxJson> askExchange(String biz, AskodoxJson body) => _send('POST', '/api/pos/shops/$biz/exchange', body: body);
  Future<List<AskodoxJson>> myExchanges() async => askodoxPosList((await _send('GET', '/api/pos/me/exchange'))['exchanges']);
  Future<AskodoxJson> answerExchange(String id, String answer) =>
      _send('POST', '/api/pos/me/exchange/$id/answer', body: {'answer': answer});
  Future<AskodoxJson> shopExchange(String biz) => _send('GET', '${_b(biz)}/exchange');
  Future<AskodoxJson> saveExchangePrice(String biz, String model, int basePaise) =>
      _send('POST', '${_b(biz)}/exchange/prices', body: {'model': model, 'base_paise': basePaise});
  Future<AskodoxJson> deleteExchangePrice(String biz, String id) => _send('DELETE', '${_b(biz)}/exchange/prices/$id');
  Future<AskodoxJson> offerExchange(String biz, String id, int offerPaise, {String note = ''}) =>
      _send('POST', '${_b(biz)}/exchange/$id/offer', body: {'offer_paise': offerPaise, 'note': note});
  Future<List<AskodoxJson>> monthlyPlans(String biz) async =>
      askodoxPosList((await _send('GET', '${_b(biz)}/monthly/plans'))['plans']);
  Future<AskodoxJson> saveMonthlyPlan(String biz, AskodoxJson body) =>
      _send('POST', '${_b(biz)}/monthly/plans', body: body);
  Future<AskodoxJson> monthly(String biz, {String month = ''}) =>
      _send('GET', '${_b(biz)}/monthly', query: {if (month.isNotEmpty) 'month': month});
  Future<AskodoxJson> addMonthlyMember(String biz, AskodoxJson body) =>
      _once('${_b(biz)}/monthly/members', body);
  Future<AskodoxJson> payMonthly(String biz, String member, AskodoxJson body) =>
      _once('${_b(biz)}/monthly/members/$member/pay', body);
  Future<AskodoxJson> monthlyMemberStatus(String biz, String member, String status) =>
      _send('POST', '${_b(biz)}/monthly/members/$member/status', body: {'status': status});
  /// Term memberships + attendance (owner 2026-11-27): a gym, a class, a pool ... Fees are records; reminders are drafts.
  Future<AskodoxJson> termMembers(String biz) => _send('GET', '${_b(biz)}/memberships');
  Future<AskodoxJson> addTermMember(String biz, AskodoxJson body) => _once('${_b(biz)}/memberships', body);
  Future<AskodoxJson> renewTermMember(String biz, String member, AskodoxJson body) =>
      _once('${_b(biz)}/memberships/$member/renew', body);
  Future<AskodoxJson> termMemberStatus(String biz, String member, String status) =>
      _send('POST', '${_b(biz)}/memberships/$member/status', body: {'status': status});
  Future<AskodoxJson> termAttendance(String biz) => _send('GET', '${_b(biz)}/memberships/attendance');
  Future<AskodoxJson> termVisit(String biz, String member, bool came) =>
      _send('POST', '${_b(biz)}/memberships/$member/visit', body: {'came': came});
  Future<AskodoxJson> termReport(String biz) => _send('GET', '${_b(biz)}/memberships/report');
  /// School / tuition / college register (owner 2026-11-28): classes, the day's register, gate, health room. Drafts only.
  Future<AskodoxJson> schoolClasses(String biz) => _send('GET', '${_b(biz)}/school');
  Future<AskodoxJson> schoolToday(String biz) => _send('GET', '${_b(biz)}/school/today');
  Future<AskodoxJson> schoolAddClass(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/school/classes', body: body);
  Future<AskodoxJson> schoolAddStudent(String biz, AskodoxJson body) => _send('POST', '${_b(biz)}/school/students', body: body);
  Future<AskodoxJson> schoolRegister(String biz, String cls, List<String> absent) =>
      _send('POST', '${_b(biz)}/school/classes/$cls/register', body: {'absent': absent});
  Future<AskodoxJson> schoolGate(String biz, String student, AskodoxJson body) =>
      _send('POST', '${_b(biz)}/school/students/$student/gate', body: body);
  Future<AskodoxJson> schoolSick(String biz, String student, AskodoxJson body) =>
      _send('POST', '${_b(biz)}/school/students/$student/sick', body: body);
  Future<AskodoxJson> schoolRecovered(String biz, String health) =>
      _send('POST', '${_b(biz)}/school/health/$health/recovered');
  Future<AskodoxJson> schoolReport(String biz) => _send('GET', '${_b(biz)}/school/report');
  /// Closing time: the owner's own clock time (HH:MM, or null = off) so the server can push at that time. Owner only.
  Future<void> setClosingTime(String biz, String? time) async {
    await _send('PUT', '${_b(biz)}/closing-time', body: {'closing_time': time});
  }
  /// Bills & warranty: a photo of the paper -> its facts for the person to check. Nothing is kept on the server.
  Future<AskodoxJson> vaultRead(List<AskodoxJson> images) =>
      _send('POST', '/api/me/vault/read', body: {'images': images}, timeout: const Duration(seconds: 60));
  /// Cash count (owner 2026-12-01): one photo of notes / coins -> lines + total. Nothing is stored.
  /// Count ANY thing from a photo (owner 2026-12-01): {data, mime, what} -> {count, what, points 0-1000, hints}.
  Future<AskodoxJson> photoCountRead(AskodoxJson photo) =>
      _send('POST', '/api/me/photo-count/read', body: photo, timeout: const Duration(seconds: 60));
  /// Camera AI (owner 2026-12-11): pair a listening phone, and tell it a fixed alert kind (no picture, no sound).
  Future<AskodoxJson> cameraAiPairStart() => _send('POST', '/api/camera-ai/pair/start');
  Future<AskodoxJson> cameraAiPairJoin(String code) => _send('POST', '/api/camera-ai/pair/join', body: {'code': code});
  Future<AskodoxJson> cameraAiListeners() => _send('GET', '/api/camera-ai/listeners');
  Future<AskodoxJson> cameraAiApprove(String listener, bool yes) =>
      _send('POST', '/api/camera-ai/listeners/${Uri.encodeComponent(listener)}/approve', body: {'yes': yes});
  Future<AskodoxJson> cameraAiRemove(String other) =>
      _send('DELETE', '/api/camera-ai/listeners/${Uri.encodeComponent(other)}');
  Future<AskodoxJson> cameraAiAlert(String kind, String lang, {String pushToken = ''}) => _send(
      'POST', '/api/camera-ai/alert', body: {'kind': kind, 'lang': lang, if (pushToken.isNotEmpty) 'push_token': pushToken});
  Future<AskodoxJson> cameraAiAlerts() => _send('GET', '/api/camera-ai/alerts');
  Future<AskodoxJson> cashCountRead(AskodoxJson photo) =>
      _send('POST', '/api/me/cash-count/read', body: photo, timeout: const Duration(seconds: 60));
  /// Cash count from a video of notes counted by hand (owner 2026-12-02): approximate total + range. Long: frames read.
  Future<AskodoxJson> cashCountVideo(AskodoxUpload video) =>
      _sendVideo('/api/me/cash-count/video/file', '/api/me/cash-count/video', video, const Duration(seconds: 200));
  /// Live counter: one small camera frame -> the single note / coin in the box (value 0 = none).
  Future<AskodoxJson> cashCountOne(AskodoxJson frame) =>
      _send('POST', '/api/me/cash-count/one', body: frame, timeout: const Duration(seconds: 15));
  /// Note check (owner 2026-12-01): one note in flat / tilt / light (+ uv) photos -> RBI marks seen. Nothing stored.
  /// Product check (owner 2026-12-05): front / back label / barcode photos -> label, seal, expiry, how to verify.
  Future<AskodoxJson> productCheck(List<AskodoxJson> photos) =>
      _send('POST', '/api/me/product-check', body: {'photos': photos}, timeout: const Duration(seconds: 75));
  Future<AskodoxJson> noteCheck(List<AskodoxJson> photos) =>
      _send('POST', '/api/me/cash-count/note-check', body: {'photos': photos}, timeout: const Duration(seconds: 75));
  Future<List<AskodoxJson>> myMemberships() async =>
      askodoxPosList((await _send('GET', '/api/pos/me/memberships'))['memberships']);
  Future<AskodoxJson> membershipCheckIn(String biz, String code) =>
      _send('POST', '/api/pos/me/memberships/$biz/check-in', body: {'code': code});
  Future<List<AskodoxJson>> myMonthly() async => askodoxPosList((await _send('GET', '/api/pos/me/monthly'))['plans']);
  /// Business Kit (owner 2026-11-24): what customers ask this shop + the owner's answers (owner only).
  Future<AskodoxJson> shopQuestions(String id) => _send('GET', '/api/shops/$id/questions');
  /// Answers given once ({question key: answer}); customers asking in the chat then get them.
  Future<AskodoxJson> saveShopAnswers(String id, Map<String, String> answers) =>
      _send('PUT', '/api/shops/$id/answers', body: {'answers': answers});
  /// The list alone: each picture is opened by the post's own id when it comes into view (an older server sends them inside).
  Future<List<AskodoxJson>> myFeed() async =>
      askodoxPosList((await _send('GET', '/api/me/feed', query: {'pictures': 0}))['posts']);
  Future<AskodoxJson> checkGstin(String gstin) => _send('GET', '/api/pos/gstin/${Uri.encodeComponent(gstin)}');
  Future<List<AskodoxJson>> products(String id, {String q = ''}) async =>
      askodoxPosList((await _send('GET', '${_b(id)}/products', query: {if (q.isNotEmpty) 'q': q}))['products']);
  /// The items that can go on a BILL: never a bought item with no selling price (`buy_only`, owner 2026-11-26).
  Future<List<AskodoxJson>> sellableProducts(String id) async =>
      [for (final p in await products(id)) if (p['buy_only'] != true) p];
  Future<AskodoxJson> addProduct(String id, AskodoxJson body) => _once('${_b(id)}/products', body);
  /// Combo offers of the shop (2-6 items for one price).
  Future<List<AskodoxJson>> combos(String id) async => askodoxPosList((await _send('GET', '${_b(id)}/combos'))['combos']);
  Future<List<AskodoxJson>> saveCombos(String id, List<AskodoxJson> combos) async =>
      askodoxPosList((await _send('PUT', '${_b(id)}/combos', body: {'combos': combos}))['combos']);
  /// One packet photo -> name, MRP, expiry, barcode for the new-item form (owner 2026-11-19). Nothing is saved.
  Future<AskodoxJson> productPhoto(String id, List<AskodoxJson> images) =>
      _send('POST', '${_b(id)}/products/photo', body: {'images': images}, timeout: const Duration(seconds: 60));
  Future<AskodoxJson> updateProduct(String id, String productId, AskodoxJson body) =>
      _send('PATCH', '${_b(id)}/products/$productId', body: body);
  Future<AskodoxJson> stock(String id, AskodoxJson body) => _once('${_b(id)}/stock', body);
  Future<List<AskodoxJson>> customers(String id, {String q = ''}) async {
    final out = await _send('GET', '${_b(id)}/customers', query: {if (q.isNotEmpty) 'q': q});
    final rows = askodoxPosList(out['customers']);
    if (q.isEmpty) (out['more'] == true || (out['more'] == null && rows.length >= 500)) ? _cutCustomers.add(id) : _cutCustomers.remove(id);
    return rows;
  }

  /// The list of all customers was longer than one answer (an older server stopped at 500 without a word): a name that is not in it
  /// is looked for with `q`.
  bool customersCut(String id) => _cutCustomers.contains(id);
  final _cutCustomers = <String>{};
  Future<AskodoxJson> addCustomer(String id, AskodoxJson body) => _once('${_b(id)}/customers', body);
  /// People who ordered / got a bill but are not in the list (owner 2026-11-24); saved only on a tap.
  Future<List<AskodoxJson>> customerSuggestions(String id) async =>
      askodoxPosList((await _send('GET', '${_b(id)}/customers/suggestions'))['suggestions']);
  Future<AskodoxJson> skipCustomerSuggestion(String id, String phone) =>
      _send('POST', '${_b(id)}/customers/suggestions/skip', body: {'phone': phone});
  Future<AskodoxJson> customer(String id, String customerId) => _send('GET', '${_b(id)}/customers/$customerId');
  Future<AskodoxJson> setCustomerPrice(String id, String customerId, String productId, int? paise) =>
      _send('PUT', '${_b(id)}/customers/$customerId/prices/$productId', body: {'price_paise': paise});
  Future<AskodoxJson> collect(String id, String customerId, AskodoxJson body) =>
      _once('${_b(id)}/customers/$customerId/payments', body);
  Future<AskodoxJson> statement(String id, String customerId, String month) =>
      _send('GET', '${_b(id)}/customers/$customerId/statement', query: {'month': month});
  /// [here] false (or a bill made with no net) = sent later, maybe from another place.
  Future<AskodoxJson> createInvoice(String id, AskodoxJson body, {bool here = true}) =>
      _made(id, _once('${_b(id)}/invoices', body), here: here && body['offline'] != true);
  Future<List<AskodoxJson>> invoices(String id, {String dateFrom = '', String dateTo = '', int limit = 200}) async =>
      askodoxPosList((await invoicePage(id, dateFrom: dateFrom, dateTo: dateTo, limit: limit))['invoices']);

  /// One page of bills, newest first: `count` = all there are, `more` = there are older ones. [before] = the last one the phone has.
  Future<AskodoxJson> invoicePage(String id, {String dateFrom = '', String dateTo = '', int limit = 200, String before = ''}) =>
      _send('GET', '${_b(id)}/invoices', query: {
        if (limit != 200) 'limit': limit, // 200 = what the server gives when nothing is said
        if (dateFrom.isNotEmpty) 'date_from': dateFrom,
        if (dateTo.isNotEmpty) 'date_to': dateTo,
        if (before.isNotEmpty) 'before': before,
      });
  Future<AskodoxJson> invoice(String id, String invoiceId) => _send('GET', '${_b(id)}/invoices/$invoiceId');
  Future<AskodoxJson> creditNote(String id, String invoiceId, AskodoxJson body) =>
      _once('${_b(id)}/invoices/$invoiceId/credit-notes', body);
  Future<AskodoxJson> cancel(String id, String invoiceId, String reason) =>
      _send('POST', '${_b(id)}/invoices/$invoiceId/cancel', body: {'reason': reason});
  Future<AskodoxJson> day(String id, String date) => _send('GET', '${_b(id)}/day/$date');
  /// Seconds a bill took over the last [days] days, by way (owner 2026-12-18: measured before the counter camera).
  Future<AskodoxJson> billSpeed(String id, {int days = 7}) => _send('GET', '${_b(id)}/bill-speed', query: {'days': '$days'});
  Future<AskodoxJson> closeDay(String id, AskodoxJson body) => _send('POST', '${_b(id)}/day-close', body: body);
  // ---- Shop link (shop_links.py): askodox.com/s/<slug>; only the owner saves, managers read it + its counts.
  /// A tapped `askodox.com/s/<slug>`: which shop it is and whether its menu may be shown ({} = no such link).
  Future<AskodoxJson> shopOfLink(String slug) => _send('GET', '/api/pos/shop-links/open', query: {'slug': slug});
  Future<AskodoxJson> shopLink(String id) => _send('GET', '${_b(id)}/link');
  Future<AskodoxJson> checkShopLink(String id, String slug) => _send('GET', '${_b(id)}/link/check', query: {'slug': slug});
  Future<AskodoxJson> saveShopLink(String id, AskodoxJson body) => _send('PUT', '${_b(id)}/link', body: body);
  // ---- QR print (pos_print.py, owner 2026-12-13): customer files -> quote -> desk order; the shop prints. Every total
  // comes from the server's quote; the app never adds prices.
  Future<AskodoxJson> printInfoBySlug(String slug) => _send('GET', '/api/pos/shop-links/$slug/print-info');
  Future<AskodoxJson> printInfo(String biz) => _send('GET', '/api/pos/order-desk/$biz/print');

  /// ONE file per call (the server reads it as a stream). Answers {token, pages, kind} from the server's `url`.
  Future<AskodoxJson> printUpload(String biz, List<int> bytes, String name, {String draft = ''}) async {
    if (authToken == null) throw const AskodoxPosException('sign_in');
    final result = await _client.upload('/api/pos/order-desk/$biz/print/files',
        bytes: bytes,
        fileName: name,
        options: _opts({if (draft.isNotEmpty) 'draft': draft}, const Duration(seconds: 120)));
    if (result is ApiError<Uri>) _fail(result);
    final url = (result as ApiSuccess<Uri>).data;
    final segments = url.pathSegments.where((s) => s.isNotEmpty).toList();
    return {
      'token': segments.isEmpty ? '' : segments.last,
      'pages': int.tryParse(url.queryParameters['pages'] ?? '') ?? 0,
      'kind': url.queryParameters['kind'] ?? 'pdf',
    };
  }

  Future<AskodoxJson> printFile(String biz, String token) => _send('GET', '/api/pos/order-desk/$biz/print/files/$token');
  Future<AskodoxJson> printDropDraft(String biz, String draft) => _send('DELETE', '/api/pos/order-desk/$biz/print/drafts/$draft');
  Future<AskodoxJson> printQuote(String biz, AskodoxJson block) =>
      _send('POST', '/api/pos/order-desk/$biz/print/quote', body: block, timeout: const Duration(seconds: 40));
  Future<AskodoxJson> printPay(String orderId) => _send('POST', '/api/pos/order-desk/mine/$orderId/print/pay');
  Future<AskodoxJson> printSaidPaid(String orderId) => _send('POST', '/api/pos/order-desk/mine/$orderId/print/paid');
  Future<AskodoxJson> printRates(String id) => _send('GET', '${_b(id)}/print/rates');
  Future<AskodoxJson> printRatesPreview(String id, String text) =>
      _send('POST', '${_b(id)}/print/rates/preview', body: {'text': text});
  Future<AskodoxJson> printRatesSave(String id, List<AskodoxJson> rows,
          {String answer = 'yes', int? gstBp, bool withGst = false}) =>
      _send('PUT', '${_b(id)}/print/rates',
          body: {'rows': rows, 'answer': answer, if (gstBp != null) 'gst_bp': gstBp, 'with_gst': withGst});
  Future<AskodoxJson> printOk(String id, String orderId) => _send('POST', '${_b(id)}/desk/orders/$orderId/print/ok');
  Future<AskodoxJson> printClaim(String id, String orderId) =>
      _send('POST', '${_b(id)}/desk/orders/$orderId/print/claim', timeout: const Duration(seconds: 40));
  Future<AskodoxJson> printLink(String id, String orderId, {String fileId = ''}) =>
      _send('POST', '${_b(id)}/desk/orders/$orderId/print/link', body: {'file_id': fileId});
  Future<AskodoxJson> printPrinted(String id, String orderId) => _send('POST', '${_b(id)}/desk/orders/$orderId/print/printed');
  Future<AskodoxJson> printMoney(String id, String orderId, String method) =>
      _send('POST', '${_b(id)}/desk/orders/$orderId/print/money', body: {'method': method});
  Future<AskodoxJson> printDevices(String id) => _send('GET', '${_b(id)}/print/devices');
  Future<AskodoxJson> printDevicePreview(String id, String code) =>
      _send('POST', '${_b(id)}/print/devices/preview', body: {'code': code});
  Future<AskodoxJson> printDevicePair(String id, String code) => _send('POST', '${_b(id)}/print/devices', body: {'code': code});
  Future<AskodoxJson> printDeviceRemove(String id, String deviceId) => _send('DELETE', '${_b(id)}/print/devices/$deviceId');
  Future<AskodoxJson> gstReport(String id, String from, String to) =>
      _send('GET', '${_b(id)}/reports/gst', query: {'date_from': from, 'date_to': to});
  Future<List<AskodoxJson>> members(String id) async => askodoxPosList((await _send('GET', '${_b(id)}/members'))['members']);
  Future<AskodoxJson> setMember(String id, String phone, String role, {String? label, bool? acceptsOrders, List<String>? tools}) =>
      _send('POST', '${_b(id)}/members', body: {
        'phone': phone,
        'role': role,
        if (label != null && label.trim().isNotEmpty) 'label': label.trim(),
        if (acceptsOrders != null) 'accepts_orders': acceptsOrders,
        if (tools != null) 'tools': tools,
      });
  /// Edit a staff member's role / spoken name / "may accept orders" / pause, or bring a removed one back (send their
  /// role), by the last 4 digits in the list.
  Future<AskodoxJson> editMember(String id, String ref, {String? role, String? label, bool? acceptsOrders, bool? paused, List<String>? tools}) =>
      _send('PATCH', '${_b(id)}/members/$ref', body: {
        if (role != null) 'role': role,
        if (label != null) 'label': label,
        if (acceptsOrders != null) 'accepts_orders': acceptsOrders,
        if (paused != null) 'paused': paused,
        if (tools != null) 'tools': tools,
      });
  Future<AskodoxJson> removeMember(String id, String ref) => _send('DELETE', '${_b(id)}/members/$ref');
  // restaurant
  Future<List<AskodoxJson>> tables(String id) async => askodoxPosList((await _send('GET', '${_b(id)}/tables'))['tables']);
  Future<AskodoxJson> addTable(String id, String name, {String area = '', int seats = 4}) =>
      _send('POST', '${_b(id)}/tables', body: {'name': name, 'area': area, 'seats': seats});
  Future<AskodoxJson> openOrder(String id, {String? tableId, String kind = 'dine_in', int guests = 0}) =>
      _send('POST', '${_b(id)}/orders', body: {'kind': kind, if (tableId != null) 'table_id': tableId, 'guests': guests});
  Future<List<AskodoxJson>> openOrders(String id) async => askodoxPosList((await _send('GET', '${_b(id)}/orders'))['orders']);
  Future<AskodoxJson> order(String id, String orderId) => _send('GET', '${_b(id)}/orders/$orderId');
  Future<AskodoxJson> addOrderItems(String id, String orderId, List<AskodoxJson> items) =>
      _send('POST', '${_b(id)}/orders/$orderId/items', body: {'items': items});
  Future<AskodoxJson> removeOrderItem(String id, String orderId, String itemId, {String reason = ''}) =>
      _send('POST', '${_b(id)}/orders/$orderId/items/$itemId/remove', body: {'reason': reason});
  Future<AskodoxJson> sendKot(String id, String orderId) => _send('POST', '${_b(id)}/orders/$orderId/kot');
  Future<AskodoxJson> moveOrder(String id, String orderId, String tableId) =>
      _send('POST', '${_b(id)}/orders/$orderId/move', body: {'table_id': tableId});
  Future<AskodoxJson> billOrder(String id, String orderId, AskodoxJson body) =>
      _made(id, _once('${_b(id)}/orders/$orderId/bill', body));
  Future<AskodoxJson> voidOrder(String id, String orderId, String reason) =>
      _send('POST', '${_b(id)}/orders/$orderId/void', body: {'reason': reason});
  Future<List<AskodoxJson>> kitchen(String id) async => askodoxPosList((await _send('GET', '${_b(id)}/kitchen'))['kots']);
  Future<AskodoxJson> setKotStatus(String id, String kotId, String status) =>
      _send('POST', '${_b(id)}/kitchen/$kotId', body: {'status': status});
  // held bills / quotations (not financial records)
  Future<List<AskodoxJson>> drafts(String id, {String kind = ''}) async =>
      askodoxPosList((await _send('GET', '${_b(id)}/drafts', query: {if (kind.isNotEmpty) 'kind': kind}))['drafts']);
  Future<AskodoxJson> saveDraft(String id, AskodoxJson body) => _send('POST', '${_b(id)}/drafts', body: body);
  Future<AskodoxJson> deleteDraft(String id, String draftId) => _send('DELETE', '${_b(id)}/drafts/$draftId');

  // Business CRM (pos_crm.py): leads, enquiries, quotations, follow-ups, complaints, customer history, reports.
  String _c(String id) => '${_b(id)}/crm';
  Future<AskodoxJson> crmPipeline(String id, {bool mine = false}) =>
      _send('GET', '${_c(id)}/pipeline', query: {if (mine) 'mine': 'true'});
  Future<List<AskodoxJson>> crmStaff(String id) async => askodoxPosList((await _send('GET', '${_c(id)}/staff'))['staff']);
  Future<List<AskodoxJson>> crmLeads(String id,
          {String stage = '', String kind = '', String q = '', bool mine = false, String customerId = ''}) async =>
      askodoxPosList((await _send('GET', '${_c(id)}/leads', query: {
        if (stage.isNotEmpty) 'stage': stage,
        if (kind.isNotEmpty) 'kind': kind,
        if (q.isNotEmpty) 'q': q,
        if (mine) 'mine': 'true',
        if (customerId.isNotEmpty) 'customer_id': customerId,
      }))['leads']);
  Future<AskodoxJson> crmAddLead(String id, AskodoxJson body) => _once('${_c(id)}/leads', body);
  Future<AskodoxJson> crmLead(String id, String leadId) => _send('GET', '${_c(id)}/leads/$leadId');
  Future<AskodoxJson> crmUpdateLead(String id, String leadId, AskodoxJson body) =>
      _send('PATCH', '${_c(id)}/leads/$leadId', body: body);
  Future<AskodoxJson> crmLeadToCustomer(String id, String leadId, AskodoxJson body) =>
      _send('POST', '${_c(id)}/leads/$leadId/customer', body: body);
  Future<AskodoxJson> crmActivity(String id, AskodoxJson body) => _send('POST', '${_c(id)}/activity', body: body);
  Future<List<AskodoxJson>> crmFollowups(String id, {String when = 'due', bool mine = false}) async =>
      askodoxPosList((await _send('GET', '${_c(id)}/followups', query: {'when': when, if (mine) 'mine': 'true'}))['followups']);
  Future<AskodoxJson> crmAddFollowup(String id, AskodoxJson body) => _once('${_c(id)}/followups', body);
  Future<AskodoxJson> crmCloseFollowup(String id, String followupId, AskodoxJson body) =>
      _send('POST', '${_c(id)}/followups/$followupId/close', body: body);
  Future<List<AskodoxJson>> crmQuotations(String id) async =>
      askodoxPosList((await _send('GET', '${_c(id)}/quotations'))['quotations']);
  Future<AskodoxJson> crmSetQuote(String id, String draftId, AskodoxJson body) =>
      _send('PUT', '${_c(id)}/quotations/$draftId', body: body);
  Future<List<AskodoxJson>> crmComplaints(String id, {String status = '', String customerId = ''}) async =>
      askodoxPosList((await _send('GET', '${_c(id)}/complaints', query: {
        if (status.isNotEmpty) 'status': status,
        if (customerId.isNotEmpty) 'customer_id': customerId,
      }))['complaints']);
  Future<AskodoxJson> crmAddComplaint(String id, AskodoxJson body) => _once('${_c(id)}/complaints', body);
  Future<AskodoxJson> crmComplaint(String id, String complaintId) => _send('GET', '${_c(id)}/complaints/$complaintId');
  Future<AskodoxJson> crmUpdateComplaint(String id, String complaintId, AskodoxJson body) =>
      _send('PATCH', '${_c(id)}/complaints/$complaintId', body: body);
  Future<AskodoxJson> crmCustomerHistory(String id, String customerId) =>
      _send('GET', '${_c(id)}/customers/$customerId/history');
  Future<AskodoxJson> crmReport(String id, String from, String to) =>
      _send('GET', '${_c(id)}/report', query: {'date_from': from, 'date_to': to});

  // Role-based AI agents (pos_agents.py): facts from the shop's records; sensitive actions wait for approval.
  Future<List<AskodoxJson>> agents(String id) async => askodoxPosList((await _send('GET', '${_b(id)}/agents'))['agents']);
  Future<AskodoxJson> agentAsk(String id, String agent, String question, String locale) =>
      _send('POST', '${_b(id)}/agents/$agent/ask', body: {'question': question, 'locale': locale});
  Future<AskodoxJson> agentPropose(String id, String agent, String action, AskodoxJson params) =>
      _send('POST', '${_b(id)}/agents/$agent/actions', body: {'action': action, 'params': params});
  Future<List<AskodoxJson>> agentActions(String id, {String status = ''}) async => askodoxPosList(
      (await _send('GET', '${_b(id)}/agent-actions', query: {if (status.isNotEmpty) 'status': status}))['actions']);
  Future<AskodoxJson> agentDecide(String id, String actionId, bool approve, {String note = ''}) =>
      _send('POST', '${_b(id)}/agent-actions/$actionId/decision', body: {'approve': approve, 'note': note});
  // Agent team (owner 2026-11-28): one read for the map, the owner's team settings.
  Future<AskodoxJson> agentTeam(String id) => _send('GET', '${_b(id)}/agent-team');
  Future<AskodoxJson> agentSettings(String id) => _send('GET', '${_b(id)}/agent-settings');
  Future<AskodoxJson> setAgentSettings(String id, {List<String>? agentsOff, String? approvers}) =>
      _send('PUT', '${_b(id)}/agent-settings', body: {if (agentsOff != null) 'agents_off': agentsOff, if (approvers != null) 'approvers': approvers});
  Future<AskodoxJson> buyerAgentAsk(String question, String locale) =>
      _send('POST', '/api/pos/me/agents/buyer/ask', body: {'question': question, 'locale': locale});

  // suppliers / purchases / batches
  Future<List<AskodoxJson>> suppliers(String id) async => askodoxPosList((await _send('GET', '${_b(id)}/suppliers'))['suppliers']);
  Future<AskodoxJson> addSupplier(String id, AskodoxJson body) => _once('${_b(id)}/suppliers', body);
  Future<AskodoxJson> supplier(String id, String supplierId) => _send('GET', '${_b(id)}/suppliers/$supplierId');
  Future<AskodoxJson> paySupplier(String id, String supplierId, AskodoxJson body) =>
      _once('${_b(id)}/suppliers/$supplierId/payments', body);
  Future<AskodoxJson> supplierStatement(String id, String supplierId, String month) =>
      _send('GET', '${_b(id)}/suppliers/$supplierId/statement', query: {'month': month});
  Future<List<AskodoxJson>> purchases(String id, {String supplierId = ''}) async =>
      askodoxPosList((await _send('GET', '${_b(id)}/purchases', query: {if (supplierId.isNotEmpty) 'supplier_id': supplierId}))['purchases']);
  Future<AskodoxJson> recordPurchase(String id, AskodoxJson body) => _send('POST', '${_b(id)}/purchases', body: body);
  /// Supplier bill PHOTO -> preview (nothing saved); the confirmed bill is saved in one call (owner 2026-11-19).
  // Camera Study (owner 2026-11-30): the owner allows, records, approves the proposed setup.
  /// Shop CCTV + AI (owner 2026-12-01): setup, one picture -> numbers, today's counts beside the bills.
  Future<AskodoxJson> shopCameras(String id) => _send('GET', '${_b(id)}/cameras');
  Future<AskodoxJson> saveShopCameras(String id, AskodoxJson body) => _send('PUT', '${_b(id)}/cameras', body: body);

  /// Rack areas at setup (owner 2026-12-20): ONE camera picture -> where each rack is ({racks: [{name, box}]}).
  /// Nothing is saved until the owner says yes; the picture is not kept.
  Future<AskodoxJson> findCameraRacks(String id, List<int> picture, String mime, List<String> names) =>
      _send('POST', '${_b(id)}/cameras/find-racks',
          body: {'data': base64Encode(picture), 'mime': mime, 'names': names});
  Future<AskodoxJson> shopCameraRead(String id, int cam, AskodoxJson picture) =>
      _send('POST', '${_b(id)}/cameras/$cam/read', body: picture, timeout: const Duration(seconds: 60));
  Future<AskodoxJson> shopCamerasToday(String id) => _send('GET', '${_b(id)}/cameras/today');
  /// Camera trial (owner 2026-12-18): the shop's own yes, a 2-3 day look, report + estimate, yes / no / stop.
  Future<AskodoxJson> cameraTrial(String id) => _send('GET', '${_b(id)}/camera-trial');
  Future<AskodoxJson> cameraTrialConsent(String id, String version, {bool pictures = false}) =>
      _send('POST', '${_b(id)}/camera-trial/consent', body: {'version': version, 'pictures': pictures});
  Future<AskodoxJson> cameraTrialNotNow(String id) => _send('POST', '${_b(id)}/camera-trial/not-now');
  Future<AskodoxJson> cameraTrialReport(String id) => _send('GET', '${_b(id)}/camera-trial/report');
  /// Trial moment picture (slice 1b): the phone's blurred small JPEG for one token the server asked for.
  Future<AskodoxJson> cameraTrialMoment(String id, String token, String data) =>
      _send('POST', '${_b(id)}/camera-trial/moment', body: {'token': token, 'data': data});
  Future<AskodoxJson> cameraTrialMomentPicture(String id, int momentId) =>
      _send('GET', '${_b(id)}/camera-trial/moment/$momentId');
  Future<AskodoxJson> cameraTrialAnswer(String id, String answer, {int plan = 0}) =>
      _send('POST', '${_b(id)}/camera-trial/answer', body: {'answer': answer, 'plan': plan});
  /// Camera jobs (owner 2026-12-18): who gets which camera job (yes / no / stop) and the work the cameras send.
  Future<AskodoxJson> cameraJobs(String id) => _send('GET', '${_b(id)}/camera-jobs');
  Future<AskodoxJson> cameraJobsAssign(String id, String answer, Map<String, List<String>> members) =>
      _send('POST', '${_b(id)}/camera-jobs/assign', body: {'answer': answer, 'members': members});
  Future<AskodoxJson> cameraJobsNight(String id, String answer) =>
      _send('POST', '${_b(id)}/camera-jobs/night', body: {'answer': answer});
  Future<AskodoxJson> cameraJobsMark(String id, String item, String what) =>
      _send('POST', '${_b(id)}/camera-jobs/$item/${what == 'going' ? 'going' : 'done'}');
  /// Team report (boards 18/19): a boss's yes / no (later) / stop / on to one cross-check question.
  Future<AskodoxJson> cameraJobsTeam(String id, String q, String answer) =>
      _send('POST', '${_b(id)}/camera-jobs/team', body: {'q': q, 'answer': answer});
  /// Camera team slice 4: a boss's smoke / night / long-line switches, and the answer to a red alarm (no / stop).
  Future<AskodoxJson> cameraJobsChecks(String id, Map<String, Object?> body) =>
      _send('POST', '${_b(id)}/camera-jobs/checks', body: body);
  Future<AskodoxJson> cameraJobsRed(String id, String item, String answer) =>
      _send('POST', '${_b(id)}/camera-jobs/$item/red', body: {'answer': answer});
  /// Camera team slice 5: any member's "where is X?" -> stock + the camera racks that carry that word.
  Future<AskodoxJson> cameraJobsWhere(String id, String q) =>
      _send('POST', '${_b(id)}/camera-jobs/where', body: {'q': q});
  /// Gate check: ONE photo of the cart and the bill (faces already blurred on this phone); the guard's fine / different.
  Future<AskodoxJson> cameraJobsGate(String id, String b64) =>
      _send('POST', '${_b(id)}/camera-jobs/gate', body: {'data': b64, 'mime': 'image/jpeg'});
  Future<AskodoxJson> cameraJobsGateAnswer(String id, String token, String answer) =>
      _send('POST', '${_b(id)}/camera-jobs/gate/${Uri.encodeComponent(token)}', body: {'answer': answer});
  /// Camera team slice 6 (board 30): every shop where the person may read reports, today's camera work.
  Future<AskodoxJson> cameraChain() => _send('GET', '/api/pos/camera-chain');
  /// Camera eyes (owner 2026-12-10): plan, the camera phone's own calls (secret header), sealed boxes, night alarm.
  Future<AskodoxJson> eyesPlan(String id) => _send('GET', '${_b(id)}/camera-eyes/plan');
  Future<AskodoxJson> eyesDevice(String id, {String pushToken = '', String kid = ''}) =>
      _send('POST', '${_b(id)}/camera-eyes/device', body: {'push_token': pushToken, 'kid': kid});
  Map<String, String> _eyes(String secret) => {'X-Eyes-Device': secret};
  Future<AskodoxJson> eyesAlive(String id, String secret, {String? guardFrom, String? guardTo, String? pushToken}) =>
      _send('POST', '${_b(id)}/camera-eyes/alive',
          body: {'guard_from': guardFrom, 'guard_to': guardTo, 'push_token': pushToken}, headers: _eyes(secret));
  Future<AskodoxJson> eyesPutBox(String id, String secret, String box, {bool news = false, String? hint}) =>
      _send('POST', '${_b(id)}/camera-eyes/relay',
          body: {'box': box, 'news': news, if (hint != null) 'hint': hint}, headers: _eyes(secret));
  /// Phase 2 (owner 2026-12-11): a table the camera saw taken / free again (only the camera's own sittings).
  Future<AskodoxJson> eyesTable(String id, String secret, String tableId, bool sat) => _send(
      'POST', '${_b(id)}/camera-eyes/table/${Uri.encodeComponent(tableId)}/${sat ? 'sat' : 'left'}',
      headers: _eyes(secret));
  /// Phase 2 F1: the business day's weighed bill lines, and bills made from the camera's counter-scale sales.
  Future<AskodoxJson> eyesWeighed(String id, String day) =>
      _send('GET', '${_b(id)}/camera-eyes/weighed', query: {'day': day});
  Future<AskodoxJson> eyesSalesBills(String id, String day, List<AskodoxJson> rows) =>
      _send('POST', '${_b(id)}/camera-eyes/sales-bills', body: {'day': day, 'rows': rows});
  /// Phase 2 F3: one check-in reminder to each staff member who has not checked in today (owner / manager).
  Future<AskodoxJson> attendanceRemind(String id) => _send('POST', '${_b(id)}/attendance/remind');
  Future<AskodoxJson> eyesBoxes(String id, int after) =>
      _send('GET', '${_b(id)}/camera-eyes/relay', query: {'after': after});
  Future<AskodoxJson> eyesAlert(String id, String secret, String camName) =>
      _send('POST', '${_b(id)}/camera-eyes/alert', body: {'cam_name': camName}, headers: _eyes(secret));
  /// Owner 2026-12-20: the person's own phone, while it records, saw a rush -> one loud ASKODOX alarm on the owner's
  /// phone (never WhatsApp); [pushToken] = this phone, which is skipped.
  Future<AskodoxJson> eyesOwnAlert(String id, {String kind = 'rush', required int people, String pushToken = ''}) =>
      _send('POST', '${_b(id)}/camera-eyes/own-alert', body: {'kind': kind, 'people': people, 'push_token': pushToken});
  Future<AskodoxJson> eyesAlerts(String id) => _send('GET', '${_b(id)}/camera-eyes/alerts');
  Future<AskodoxJson> eyesListen(String id, bool on) => _send('POST', '${_b(id)}/camera-eyes/listen', body: {'on': on});
  Future<AskodoxJson> eyesQuiet(String id) => _send('POST', '${_b(id)}/camera-eyes/quiet');
  Future<AskodoxJson> eyesGuess(String id, String base64Jpeg) => _send('POST', '${_b(id)}/camera-eyes/guess',
      body: {'data': base64Jpeg, 'mime': 'image/jpeg'}, timeout: const Duration(seconds: 60));
  /// The one plan card (owner 2026-12-22): one blurred picture of each camera (at most 8 a call) -> the task each fits.
  Future<AskodoxJson> eyesPlanLook(String id, String setup, List<AskodoxJson> cams, {List<String> given = const []}) =>
      _send('POST', '${_b(id)}/camera-eyes/plan-look',
          body: {'setup': setup, 'cams': cams, 'given': given}, timeout: const Duration(seconds: 90));
  /// One camera page (owner 2026-12-25): his own words -> this shop's camera job ({read, task, near, question}).
  Future<AskodoxJson> eyesSay(String id, String words) =>
      _send('POST', '${_b(id)}/camera-eyes/say', body: {'words': words}, timeout: const Duration(seconds: 45));
  /// What a phone just stood somewhere sees from there (owner 2026-12-25); [want] = the work's key, '' = none yet.
  Future<AskodoxJson> eyesViewLook(String id, String base64Jpeg, {String want = ''}) =>
      _send('POST', '${_b(id)}/camera-eyes/view-look',
          body: {'data': base64Jpeg, 'mime': 'image/jpeg', 'want': want}, timeout: const Duration(seconds: 25));
  /// The live look (owner 2026-12-27): one picture of what he shows now, faces already blurred on this phone.
  /// [marks] = things he named himself, found again by their number.
  Future<AskodoxJson> eyesLiveLook(String id, String base64Jpeg, {String want = '', List<Map<String, Object?>> marks = const []}) =>
      _send('POST', '${_b(id)}/camera-eyes/live-look',
          body: {'data': base64Jpeg, 'mime': 'image/jpeg', 'want': want, if (marks.isNotEmpty) 'marks': marks}, timeout: const Duration(seconds: 25));

  /// His words to the live camera (owner 2026-12-28) -> names, orders, an answer.
  Future<AskodoxJson> eyesLiveOrder(String id, Map<String, Object?> body) =>
      _send('POST', '${_b(id)}/camera-eyes/live-order', body: body, timeout: const Duration(seconds: 25));

  /// Did what he ordered happen? Up to three small pictures, faces already blurred on this phone.
  Future<AskodoxJson> eyesLiveWatch(String id, Map<String, Object?> body) =>
      _send('POST', '${_b(id)}/camera-eyes/live-watch', body: body, timeout: const Duration(seconds: 40)); // it looks twice

  /// The digits of one display ('' = not sure).
  Future<String> eyesLiveRead(String id, String base64Jpeg, String name) async =>
      '${(await _send('POST', '${_b(id)}/camera-eyes/live-read', body: {'data': base64Jpeg, 'mime': 'image/jpeg', 'name': name}, timeout: const Duration(seconds: 20)))['shown'] ?? ''}';

  /// What happened in a video he recorded (owner 2026-12-25): its stills, faces already blurred on this phone.
  Future<AskodoxJson> eyesClipLook(String id, List<(int, String)> stills, int seconds) =>
      _send('POST', '${_b(id)}/camera-eyes/clip-look',
          body: {
            'seconds': seconds < 1 ? 1 : seconds,
            'stills': [for (final (at, data) in stills) {'at': at, 'data': data}],
          },
          timeout: const Duration(seconds: 110));
  Future<AskodoxJson> eyesAsk(String id, String secret, String base64Jpeg, {required int decimals}) =>
      _send('POST', '${_b(id)}/camera-eyes/ask',
      body: {'data': base64Jpeg, 'mime': 'image/jpeg', 'decimals': decimals}, headers: _eyes(secret), timeout: const Duration(seconds: 60));
  // Event clips (owner 2026-12-22, design event-clips): the ONE blurred picture of a clip -> a short line on what
  // happened. Camera phone only; AI Credits; the picture is not kept.
  Future<AskodoxJson> eyesEventLook(String id, String secret, String base64Jpeg,
          {String place = '', String task = ''}) =>
      _send('POST', '${_b(id)}/camera-eyes/event-look',
          body: {'data': base64Jpeg, 'mime': 'image/jpeg', if (place.isNotEmpty) 'place': place, if (task.isNotEmpty) 'task': task},
          headers: _eyes(secret),
          timeout: const Duration(seconds: 60));
  // Counter camera (design counter-camera): on / off, the camera phone's one hand-over picture, the asks on the counter
  // page, the price check before a yes, and the answer (yes / no / stop).
  Future<AskodoxJson> counterState(String id) => _send('GET', '${_b(id)}/counter-camera/state');
  Future<AskodoxJson> setCounterState(String id, bool on) =>
      _send('POST', '${_b(id)}/counter-camera/state', body: {'on': on});
  Future<AskodoxJson> counterSee(String id, String secret, String base64Jpeg, int seq,
          {List<String> barcodes = const [], int crossed = 0}) =>
      _send('POST', '${_b(id)}/counter-camera/see', body: {
        'data': base64Jpeg,
        'mime': 'image/jpeg',
        'seq': seq,
        if (barcodes.isNotEmpty) 'barcodes': barcodes,
        if (crossed > 0) 'crossed': crossed,
      },
          headers: _eyes(secret),
          timeout: const Duration(seconds: 60));
  Future<AskodoxJson> counterAsks(String id, {String ask = ''}) =>
      _send('GET', '${_b(id)}/counter-asks', query: {if (ask.isNotEmpty) 'ask': ask});
  Future<AskodoxJson> counterPrice(String id, String askId, List<AskodoxJson> lines) =>
      _send('POST', '${_b(id)}/counter-asks/$askId/price', body: {'lines': lines});
  Future<AskodoxJson> counterAnswer(String id, String askId, AskodoxJson body) =>
      _send('POST', '${_b(id)}/counter-asks/$askId/answer', body: body);
  // ---- Goods given, money not in (unpaid_watch.py, owner 2026-12-24).
  Future<AskodoxJson> unpaid() => _send('GET', '/api/pos/me/unpaid');
  Future<AskodoxJson> unpaidAnswer(String id, String askId, AskodoxJson body) => _send('POST', '${_b(id)}/unpaid/$askId', body: body);
  Future<AskodoxJson> unpaidSettings(String id, {bool? on, int? waitMin}) =>
      _send('PUT', '${_b(id)}/unpaid-settings', body: {if (on != null) 'on': on, if (waitMin != null) 'wait_min': waitMin});
  /// Board 12: "looks like onion, remember it at Rs 40 a kilo?" -> said 'yes' (with the price the owner said) / 'no'.
  Future<AskodoxJson> counterNewItem(String id, String askId, String name, String said, {int? pricePaise}) =>
      _send('POST', '${_b(id)}/counter-asks/$askId/new-item',
          body: {'name': name, 'said': said, if (pricePaise != null) 'price_paise': pricePaise});
  Future<AskodoxJson> cameraStudies(String id) => _send('GET', '${_b(id)}/camera-study');
  Future<AskodoxJson> cameraStudyStart(String id) => _send('POST', '${_b(id)}/camera-study');
  Future<AskodoxJson> cameraStudyDecide(String id, String sid, bool yes) =>
      _send('POST', '${_b(id)}/camera-study/$sid/decide', body: {'yes': yes});
  Future<AskodoxJson> cameraStudyClip(String id, String sid, AskodoxUpload video) => _sendVideo(
      '${_b(id)}/camera-study/$sid/clip', '${_b(id)}/camera-study/$sid/clip64', video, const Duration(seconds: 180));
  Future<AskodoxJson> cameraStudyPropose(String id, String sid, String language) =>
      _send('POST', '${_b(id)}/camera-study/$sid/propose', body: {'language': language}, timeout: const Duration(seconds: 120));
  Future<AskodoxJson> cameraStudyApply(String id, String sid, Map<String, String> answers) =>
      _send('POST', '${_b(id)}/camera-study/$sid/apply', body: {'answers': answers});
  Future<AskodoxJson> purchaseBillPhoto(String id, List<AskodoxJson> images) =>
      _send('POST', '${_b(id)}/purchases/photo', body: {'images': images}, timeout: const Duration(seconds: 90));
  Future<AskodoxJson> purchaseFromPhoto(String id, AskodoxJson body) => _send('POST', '${_b(id)}/purchases/from-photo', body: body);
  Future<AskodoxJson> cancelPurchase(String id, String purchaseId, String reason) =>
      _send('POST', '${_b(id)}/purchases/$purchaseId/cancel', body: {'reason': reason});
  Future<List<AskodoxJson>> batches(String id, String productId) async =>
      askodoxPosList((await _send('GET', '${_b(id)}/stock/$productId/batches'))['batches']);
  Future<AskodoxJson> expiryReport(String id, {int days = 30}) => _send('GET', '${_b(id)}/reports/expiry', query: {'days': days});
  Future<AskodoxJson> valuation(String id) => _send('GET', '${_b(id)}/reports/valuation');
  Future<AskodoxJson> inputTax(String id, String from, String to) =>
      _send('GET', '${_b(id)}/reports/input-tax', query: {'date_from': from, 'date_to': to});

  // selling units / serials / purchase orders
  Future<AskodoxJson> setPack(String id, String productId, AskodoxJson body) =>
      _send('PUT', '${_b(id)}/products/$productId/packs', body: body);
  Future<List<String>> serialsInStock(String id, String productId) async =>
      [for (final s in ((await _send('GET', '${_b(id)}/products/$productId/serials'))['serials'] as List? ?? const [])) '$s'];
  Future<AskodoxJson> serialLookup(String id, String serial) => _send('GET', '${_b(id)}/serials/${Uri.encodeComponent(serial)}');
  Future<List<AskodoxJson>> purchaseOrders(String id) async => askodoxPosList((await _send('GET', '${_b(id)}/purchase-orders'))['orders']);
  Future<AskodoxJson> createPurchaseOrder(String id, AskodoxJson body) => _send('POST', '${_b(id)}/purchase-orders', body: body);
  Future<AskodoxJson> purchaseOrder(String id, String poId) => _send('GET', '${_b(id)}/purchase-orders/$poId');

  // Ready-made catalogue (shop's template), item details (attributes) and online price.
  Future<AskodoxJson> product(String id, String productId) => _send('GET', '${_b(id)}/products/$productId');
  Future<AskodoxJson> catalogue(String id) => _send('GET', '${_b(id)}/catalogue');
  Future<AskodoxJson> setCatalogueTemplate(String id, String? key) =>
      _send('PUT', '${_b(id)}/catalogue', body: {'template_key': key});
  Future<AskodoxJson> importCatalogue(String id, List<AskodoxJson> items) =>
      _send('POST', '${_b(id)}/catalogue/import', body: {'items': items});
  Future<AskodoxJson> setAttributes(String id, String productId, AskodoxJson values) =>
      _send('PUT', '${_b(id)}/products/$productId/attributes', body: {'values': values});
  Future<AskodoxJson> setOnlinePrice(String id, String productId, int? paise) =>
      _send('PUT', '${_b(id)}/products/$productId/online-price', body: {'online_price_paise': paise});

  /// Rates by quantity [{min_qty_milli, price_paise per base unit}] + the least quantity (null = none).
  Future<AskodoxJson> setPricing(String id, String productId, List<AskodoxJson> tiers, int? minQtyMilli) =>
      _send('PUT', '${_b(id)}/products/$productId/pricing', body: {'tiers': tiers, 'min_qty_milli': minQtyMilli});
  Future<AskodoxJson> setPhoto(String id, String productId, String base64Image) =>
      _send('PUT', '${_b(id)}/products/$productId/photo', body: {'image_base64': base64Image});

  // The item's own page (owner 2026-12-31): what a buyer chooses there, two lines about it, up to 5 photos.
  Future<AskodoxJson> itemPage(String id, String productId) => _send('GET', '${_b(id)}/products/$productId/page');
  Future<AskodoxJson> itemPageSave(String id, String productId, {required List<AskodoxJson> choices, required String about}) =>
      _send('PUT', '${_b(id)}/products/$productId/page', body: {'choices': choices, 'about': about});
  Future<AskodoxJson> itemPhotoAdd(String id, String productId, String base64Image) =>
      _send('POST', '${_b(id)}/products/$productId/photos', body: {'image_base64': base64Image});
  Future<AskodoxJson> itemPhotoDrop(String id, String productId, String photoId) =>
      _send('DELETE', '${_b(id)}/products/$productId/photos/$photoId');

  /// The same photo in good light: `{image_base64, how: ai | light}`. Nothing is kept until the owner says yes.
  Future<AskodoxJson> photoNeat(String id, String productId, String base64Image, {String wish = ''}) =>
      _send('POST', '${_b(id)}/products/$productId/photo/neat',
          body: {'image_base64': base64Image, if (wish.isNotEmpty) 'wish': wish}, timeout: const Duration(seconds: 150));

  // Where items are offered: pos / online / both (shop default + per item; null = follow the shop).
  Future<AskodoxJson> onlineStatus(String id) => _send('GET', '${_b(id)}/online');
  Future<AskodoxJson> setOnlineDefault(String id, String channel) =>
      _send('PUT', '${_b(id)}/online', body: {'channel': channel});
  Future<AskodoxJson> setOnlineChannel(String id, String productId, String? channel) =>
      _send('PUT', '${_b(id)}/products/$productId/online', body: {'channel': channel});

  // Shop advance (store credit): every change waits for the customer's approval in their own app.
  Future<AskodoxJson> advanceSettings(String id) => _send('GET', '${_b(id)}/advance/settings');
  Future<AskodoxJson> updateAdvanceSettings(String id, AskodoxJson body) =>
      _send('PUT', '${_b(id)}/advance/settings', body: body);
  Future<AskodoxJson> customerAdvance(String id, String customerId) =>
      _send('GET', '${_b(id)}/customers/$customerId/advance');

  /// kind = deposit | redeem | refund
  Future<AskodoxJson> requestAdvance(String id, String customerId, String kind, AskodoxJson body) =>
      _once('${_b(id)}/customers/$customerId/advance/$kind', body);
  Future<AskodoxJson> withdrawAdvance(String id, String entryId) => _send('POST', '${_b(id)}/advance/$entryId/withdraw');
  Future<AskodoxJson> myAdvances() => _send('GET', '/api/pos/me/advances');
  Future<AskodoxJson> decideAdvance(String entryId, {required bool approve, String? acceptTermsVersion}) =>
      _send('POST', '/api/pos/me/advances/$entryId/decision',
          body: {'approve': approve, if (acceptTermsVersion != null) 'accept_terms_version': acceptTermsVersion});
  Future<AskodoxJson> setPurchaseOrderStatus(String id, String poId, String status) =>
      _send('POST', '${_b(id)}/purchase-orders/$poId/status', body: {'status': status});
  Future<AskodoxJson> receivePurchaseOrder(String id, String poId, AskodoxJson body) =>
      _once('${_b(id)}/purchase-orders/$poId/receive', body);

  Future<AskodoxJson> deviceSeries(String id, String deviceId) =>
      _send('POST', '${_b(id)}/device-series', body: {'device_id': deviceId});

  // Self-shopping (scan & go). Staff side:
  Future<AskodoxJson> selfShopSettings(String id) => _send('GET', '${_b(id)}/selfshop');
  Future<AskodoxJson> setSelfShop(String id, {required bool enabled, int minutes = 90}) =>
      _send('PUT', '${_b(id)}/selfshop', body: {'enabled': enabled, 'minutes': minutes});
  Future<AskodoxJson> selfShopByExitCode(String id, String code) => _send('GET', '${_b(id)}/selfshop/exit/$code');
  Future<AskodoxJson> selfShopSession(String id, String sessionId) => _send('GET', '${_b(id)}/selfshop/sessions/$sessionId');
  Future<AskodoxJson> selfShopStaffQty(String id, String sessionId, String productId, String pack, int qtyMilli) =>
      _send('PUT', '${_b(id)}/selfshop/sessions/$sessionId/items',
          body: {'product_id': productId, 'pack': pack, 'qty_milli': qtyMilli});
  Future<AskodoxJson> selfShopVerify(String id, String sessionId, List<String> barcodes) =>
      _send('POST', '${_b(id)}/selfshop/sessions/$sessionId/verify', body: {'barcodes': barcodes});
  Future<AskodoxJson> selfShopBill(String id, String sessionId, List<AskodoxJson> payments) =>
      _made(id, _send('POST', '${_b(id)}/selfshop/sessions/$sessionId/bill', body: {'payments': payments}));
  Future<AskodoxJson> selfShopStaffCancel(String id, String sessionId) =>
      _send('POST', '${_b(id)}/selfshop/sessions/$sessionId/cancel');

  // Customer side (the shopper's own phone):
  Future<AskodoxJson> selfShopJoin(String code) => _send('POST', '/api/pos/selfshop/join', body: {'code': code});
  Future<AskodoxJson> selfShopMine() => _send('GET', '/api/pos/selfshop/mine');
  Future<AskodoxJson> selfShopView(String sessionId) => _send('GET', '/api/pos/selfshop/$sessionId');
  Future<AskodoxJson> selfShopScan(String sessionId, String barcode) =>
      _send('POST', '/api/pos/selfshop/$sessionId/scan', body: {'barcode': barcode});
  Future<AskodoxJson> selfShopQty(String sessionId, String productId, String pack, int qtyMilli) =>
      _send('PUT', '/api/pos/selfshop/$sessionId/items', body: {'product_id': productId, 'pack': pack, 'qty_milli': qtyMilli});
  Future<AskodoxJson> selfShopCheckout(String sessionId) => _send('POST', '/api/pos/selfshop/$sessionId/checkout');
  Future<AskodoxJson> selfShopReopen(String sessionId) => _send('POST', '/api/pos/selfshop/$sessionId/reopen');
  Future<AskodoxJson> selfShopCancel(String sessionId) => _send('POST', '/api/pos/selfshop/$sessionId/cancel');

  // Payment voice alerts: notification events only (never bank-verified, never revenue).
  String _pa(String id) => '${_b(id)}/payment-alerts';
  Future<AskodoxJson> paymentAlertSettings(String id) => _send('GET', '${_pa(id)}/settings');
  Future<AskodoxJson> updatePaymentAlertSettings(String id, AskodoxJson body) => _send('PUT', '${_pa(id)}/settings', body: body);
  Future<AskodoxJson> registerAlertDevice(String id, AskodoxJson body) => _send('POST', '${_pa(id)}/devices', body: body);
  /// Owner 2026-11-18: each phone's payment sound (working / permission off / not answering).
  Future<AskodoxJson> paymentAlertPhones(String id) => _send('GET', '${_pa(id)}/phones');
  /// This phone says how its payment sound is (every shop row of this install). [sound] = its one sound switch.
  Future<AskodoxJson> paymentAlertHeartbeat(String deviceKey, String health, {bool? sound}) =>
      _send('POST', '/api/pos/me/payment-alerts/heartbeat',
          body: {'device_key': deviceKey, 'health': health, if (sound != null) 'sound': sound});
  /// Owner 2026-12-14: one list -- who hears the shop's payments (owner's ON / OFF), does that phone work, where the
  /// shop money reaching each phone goes.
  Future<AskodoxJson> paymentSound(String id) => _send('GET', '${_b(id)}/payment-sound');
  /// The owner's switch for one person ('owner' = the owner's own phone, else the last 4 digits).
  Future<AskodoxJson> setPaymentSoundHears(String id, String key, bool hears) =>
      _send('PUT', '${_b(id)}/payment-sound/people/$key', body: {'hears': hears});
  /// One polite push asking a staff member to let everyone hear the shop money reaching their phone (once a day).
  Future<AskodoxJson> askPaymentSoundTells(String id, String key) => _send('POST', '${_b(id)}/payment-sound/people/$key/ask');
  /// Who hears MY payments: mode all / none / some (+ chosen people refs). Returns the settings.
  Future<AskodoxJson> setAlertShare(String id, String mode, {List<String> listeners = const []}) =>
      _send('PUT', '${_pa(id)}/share', body: {'mode': mode, 'listeners': listeners});
  /// What I hear from one person (ref) or everyone ('*'): mute, or pause for N minutes (0 = resume).
  Future<AskodoxJson> setAlertListening(String id, String source, {bool? muted, int? pauseMinutes}) =>
      _send('PUT', '${_pa(id)}/listening',
          body: {'source': source, if (muted != null) 'muted': muted, if (pauseMinutes != null) 'pause_minutes': pauseMinutes});
  Future<List<AskodoxJson>> alertDevices(String id) async => askodoxPosList((await _send('GET', '${_pa(id)}/devices'))['devices']);
  Future<List<AskodoxJson>> revokeAlertDevice(String id, String deviceId) async =>
      askodoxPosList((await _send('POST', '${_pa(id)}/devices/$deviceId/revoke'))['devices']);
  Future<AskodoxJson> reportPaymentEvent(String id, AskodoxJson body) => _send('POST', '${_pa(id)}/events', body: body);
  Future<AskodoxJson> paymentEvents(String id, {String status = '', String q = '', String since = '', int limit = 100}) =>
      _send('GET', '${_pa(id)}/events', query: {
        if (status.isNotEmpty) 'status': status,
        if (q.isNotEmpty) 'q': q,
        if (since.isNotEmpty) 'since': since,
        'limit': '$limit',
      });
  // The person's OWN ways to be paid (UPI from any app's QR, bank). ASKODOX never holds money.
  Future<List<AskodoxJson>> myPaymentMethods() async =>
      askodoxPosList((await _send('GET', '/api/me/payment-methods'))['methods']);
  Future<List<AskodoxJson>> addPaymentMethod(AskodoxJson body) async =>
      askodoxPosList((await _send('POST', '/api/me/payment-methods', body: body))['methods']);
  Future<AskodoxJson> readUpiQr(String text) => _send('POST', '/api/me/payment-methods/read-qr', body: {'qr_text': text});
  Future<List<AskodoxJson>> defaultPaymentMethod(String methodId) async =>
      askodoxPosList((await _send('POST', '/api/me/payment-methods/$methodId/default'))['methods']);
  Future<List<AskodoxJson>> removePaymentMethod(String methodId) async =>
      askodoxPosList((await _send('DELETE', '/api/me/payment-methods/$methodId'))['methods']);
  // Collect to the shop's OWN UPI (amount QR) + notification matching.
  Future<AskodoxJson> collectSettings(String id) => _send('GET', '${_b(id)}/collect');
  Future<AskodoxJson> setCollectMethod(String id, String methodId) =>
      _send('PUT', '${_b(id)}/collect', body: {'method_id': methodId});
  Future<AskodoxJson> createCollectRequest(String id, int amountPaise, String label) =>
      _send('POST', '${_b(id)}/collect/requests', body: {'amount_paise': amountPaise, 'label': label});
  Future<List<AskodoxJson>> collectRequests(String id, {String only = ''}) async =>
      askodoxPosList((await _send('GET', '${_b(id)}/collect/requests', query: {if (only.isNotEmpty) 'id': only}))['requests']);
  Future<AskodoxJson> myBranches() => _send('GET', '/api/pos/me/branches');
  Future<AskodoxJson> saveBranches(String name, List<String> ids) =>
      _send('PUT', '/api/pos/me/branches', body: {'name': name, 'business_ids': ids});
  Future<AskodoxJson> leaveBranches(String biz) => _send('DELETE', '/api/pos/me/branches/$biz');
  Future<AskodoxJson> branchesOverview(String group) => _send('GET', '/api/pos/me/branches/$group/overview');
  Future<AskodoxJson> collectFor(String biz, String kind, String refId, {String month = ''}) =>
      _send('POST', '${_b(biz)}/collect/for', body: {'kind': kind, 'ref_id': refId, if (month.isNotEmpty) 'month': month});
  Future<AskodoxJson> decideCollectRequest(String id, String requestId, String action, {bool checkedBank = false}) =>
      _send('POST', '${_b(id)}/collect/requests/$requestId', body: {'action': action, 'checked_bank': checkedBank});
  Future<AskodoxJson> paymentProvider(String id) => _send('GET', '${_pa(id)}/provider');
  Future<AskodoxJson> connectPaymentProvider(String id, AskodoxJson body) => _send('PUT', '${_pa(id)}/provider', body: body);
  Future<AskodoxJson> disconnectPaymentProvider(String id) => _send('DELETE', '${_pa(id)}/provider');
  Future<AskodoxJson> createProviderQr(String id) => _send('POST', '${_pa(id)}/provider/qr');
  Future<AskodoxJson> ackPaymentEvent(String id, String eventId, String deviceId, String state) =>
      _send('POST', '${_pa(id)}/events/$eventId/ack', body: {'device_id': deviceId, 'state': state});
}

final askodoxPosRepositoryProvider = Provider<AskodoxPosRepository>((ref) {
  final session = ref.watch(authSessionProvider);
  return AskodoxPosRepository(ref.watch(apiClientProvider), authToken: session.user == null ? null : session.tokenPlaceholder,
      onWork: (shop) {
    try {
      unawaited(ref.read(askodoxShopPlaceTakerProvider).worked(shop));
    } catch (_) {} // signed out while the bill went
  });
});

const askodoxPosQueueKey = 'askodox.pos.queue.v1';
const askodoxPosSeriesKey = 'askodox.pos.series.v1';
const askodoxPosDeviceKey = 'askodox.pos.device.v1';

/// A sale made without internet: the bill number comes from THIS device's own
/// series (registered with the server while online), so numbers stay unique
/// and consecutive. The queue is plain app storage (not encrypted) and is
/// cleared on sign-out. Nothing is ever dropped silently: a rejected sale
/// stays in the queue marked with the server's reason.
class AskodoxPosOfflineQueue {
  AskodoxPosOfflineQueue(this._repo);
  final AskodoxPosRepository _repo;

  Future<List<AskodoxJson>> pending() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      return askodoxPosList(jsonDecode(prefs.getString(askodoxPosQueueKey) ?? '[]'));
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(List<AskodoxJson> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(askodoxPosQueueKey, jsonEncode(items));
  }

  Future<String> deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(askodoxPosDeviceKey);
    if (id == null) {
      id = askodoxNewTxnId().replaceFirst('pos-', 'dev-');
      await prefs.setString(askodoxPosDeviceKey, id);
    }
    return id;
  }

  /// Reserve this device's series while online (safe to call often).
  Future<AskodoxJson> ensureSeries(String businessId) async {
    final prefs = await SharedPreferences.getInstance();
    final all = askodoxPosMap(jsonDecode(prefs.getString(askodoxPosSeriesKey) ?? '{}'));
    final server = await _repo.deviceSeries(businessId, await deviceId());
    final local = askodoxPosMap(all[businessId]);
    final sameSeries = local['prefix'] == server['prefix'] && local['fy'] == server['fy'];
    final next = max(askodoxPosInt(server['next_number']), sameSeries ? askodoxPosInt(local['next']) : 0);
    all[businessId] = {'prefix': server['prefix'], 'fy': server['fy'], 'next': next};
    await prefs.setString(askodoxPosSeriesKey, jsonEncode(all));
    return askodoxPosMap(all[businessId]);
  }

  /// Next offline invoice number, or null when no series was reserved for this
  /// financial year (then the sale cannot be billed offline).
  Future<String?> takeNumber(String businessId, String fy) async {
    final prefs = await SharedPreferences.getInstance();
    final all = askodoxPosMap(jsonDecode(prefs.getString(askodoxPosSeriesKey) ?? '{}'));
    final local = askodoxPosMap(all[businessId]);
    if (local['prefix'] == null || local['fy'] != fy) return null;
    final n = askodoxPosInt(local['next']);
    all[businessId] = {...local, 'next': n + 1};
    await prefs.setString(askodoxPosSeriesKey, jsonEncode(all));
    return '${local['prefix']}/$fy/${n.toString().padLeft(6, '0')}';
  }

  Future<void> _turn = Future.value();

  /// One change of the kept list at a time, always on the list as it is NOW: a sale kept while others are being sent
  /// is never overwritten (owner 2026-12-16, bills made seconds apart).
  Future<void> _change(void Function(List<AskodoxJson> items) edit) {
    final done = _turn.then((_) async {
      final items = await pending();
      edit(items);
      await _save(items);
    });
    _turn = done.then((_) {}, onError: (_) {});
    return done;
  }

  static String _txnOf(AskodoxJson item) => '${askodoxPosMap(item['body'])['client_txn_id']}';

  Future<void> add(String businessId, AskodoxJson body) =>
      _change((items) => items.add({'business_id': businessId, 'body': body, 'status': 'pending', 'error': ''}));

  Future<({int sent, int pending, int rejected})>? _syncing;

  /// Sends every pending sale; returns (sent, stillPending, rejected). A second call while one runs gets its answer.
  Future<({int sent, int pending, int rejected})> sync() =>
      _syncing ??= _sync().whenComplete(() => _syncing = null);

  Future<({int sent, int pending, int rejected})> _sync() async {
    var sent = 0;
    for (final item in await pending()) {
      if (item['status'] == 'rejected') continue;
      final txn = _txnOf(item);
      try {
        await _repo.createInvoice('${item['business_id']}', askodoxPosMap(item['body']), here: false);
        await _change((items) => items.removeWhere((i) => _txnOf(i) == txn));
        sent += 1;
      } on AskodoxPosException catch (e) {
        if (e.retryable || e.kind == 'sign_in') break;
        await _change((items) {
          for (final i in items.where((i) => _txnOf(i) == txn)) {
            i['status'] = 'rejected';
            i['error'] = e.detail;
          }
        });
      }
    }
    final items = await pending();
    return (
      sent: sent,
      pending: items.where((i) => i['status'] == 'pending').length,
      rejected: items.where((i) => i['status'] == 'rejected').length,
    );
  }
}

final askodoxPosQueueProvider = Provider<AskodoxPosOfflineQueue>((ref) => AskodoxPosOfflineQueue(ref.watch(askodoxPosRepositoryProvider)));

/// Indian financial year label for a local date: 2026-10-23 -> "2627".
String askodoxFinancialYear(DateTime local) {
  final start = local.month >= 4 ? local.year : local.year - 1;
  return '${(start % 100).toString().padLeft(2, '0')}${((start + 1) % 100).toString().padLeft(2, '0')}';
}
