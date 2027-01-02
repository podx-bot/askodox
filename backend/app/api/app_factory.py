import os
from typing import Any

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api.appointment_location_middleware import AppointmentLocationMiddleware
from app.api.request_observability_middleware import RequestObservabilityMiddleware
from app.api.routes.command_center import router as command_center_router
from app.api.routes.db_backup import router as db_backup_router
from app.api.routes.test_reset import router as test_reset_router
from app.api.routes.admin_web import router as admin_web_router
from app.api.routes.debug import router as debug_router
from app.api.routes.discover import router as discover_router
from app.api.routes.documents import router as documents_router
from app.api.routes.fast_webhook import router as webhook_router
from app.api.routes.health import router as health_router
from app.api.routes.meta_oauth import router as meta_oauth_router
from app.api.routes.in_app_assistant import router as in_app_assistant_router
from app.api.routes.in_app_assistant import support_admin_router
from app.api.routes.in_app_deal import router as in_app_deal_router
from app.api.routes.onboarding_auth import router as onboarding_auth_router
from app.api.routes.orders import router as orders_router
from app.api.routes.product_catalog_admin import router as product_catalog_admin_router
from app.api.routes.product_catalog_self_service import router as product_catalog_self_service_router
from app.api.routes.product_search import router as product_search_router
from app.api.routes.scheduled_tasks import router as scheduled_tasks_router
from app.api.routes.vision import router as vision_router
from app.core.universal_commerce_container import UniversalCommerceAppContainer
from app.repositories.conversation_observability_repository import ConversationObservabilityRepository
from app.repositories.conversation_turn_ledger_repository import ConversationTurnLedgerRepository
from app.repositories.driver_kyc_repository import DriverKYCRepository
from app.repositories.podx_meet_repository import PodxMeetRepository
from app.repositories.user_memory_repository import UserMemoryRepository
from app.services.admin_monitoring_runtime_service import AdminMonitoringRuntimeService
from app.services.admin_monitoring_service import AdminMonitoringService
from app.services.brave_web_search_provider import BraveWebSearchProvider
from app.services.google_maps_service import GoogleMapsService
from app.services.conversation_os_runtime_service import ConversationOSRuntimeService
from app.services.customer_facing_response_policy import CustomerFacingResponsePolicy
from app.services.domain_complaint_prevention_service import DomainComplaintPreventionService
from app.services.driver_kyc_runtime_service import DriverKYCAwareConversationService, DriverKYCRuntimeService
from app.services.dynamic_role_profile_attachment_service import DynamicRoleProfileAttachmentService
from app.services.end_to_end_app_flow_service import EndToEndAppFlowService
from app.services.fresh_test_reset_service import FreshTestResetService
from app.services.live_research_aware_conversation_service import LiveResearchAwareConversationService
from app.services.multilingual_onboarding_service import MultilingualOnboardingService
from app.services.natural_conversation_orchestrator import NaturalConversationOrchestrator
from app.services.oasat_deep_research_service import OASATDeepResearchService
from app.services.oasat_live_research_service import OASATLiveResearchService
from app.services.podx_meet_aware_conversation_service import PodxMeetAwareConversationService
from app.services.podx_meet_runtime_service import PodxMeetRuntimeService
from app.services.progressive_role_profile_essentials_service import ProgressiveRoleProfileEssentialsService
from app.services.ride_settlement_runtime_service import RideSettlementRuntimeService
from app.services.runtime_complaint_prevention_service import RuntimeComplaintPreventionService
from app.services.scheduled_task_service import ScheduledTaskService
from app.services.universal_ai_assistant_service import UniversalAIAssistantService
from app.services.decision_discovery_service import DecisionDiscoveryService
from app.services.universal_category_flow_brain import UniversalCategoryFlowBrain
from app.services.universal_correction_service import UniversalCorrectionService
from app.services.universal_document_service import UniversalDocumentService
from app.services.universal_profile_summary_service import UniversalProfileSummaryService
from app.services.user_memory_service import UserMemoryService
from app.services.whatsapp_support_only_gate import WhatsAppSupportOnlyGate


from app.database.sqlite_defaults import install as _install_sqlite_wait

_install_sqlite_wait()

from app.services import photo_safety as _photo_safety  # noqa: E402

_photo_safety.install()


def on_real_server() -> bool:
    return os.getenv("APP_ENV", "").strip().lower() == "production" or bool(os.getenv("RAILWAY_ENVIRONMENT"))


def _known_sender(container: Any, headers: dict[bytes, bytes]) -> bool:
    """Asked only for a request bigger than a guest may send. Signature and age of the sign-in, or our own staff's file
    form (their right is checked by the page itself; a form goes to the disk)."""
    raw = (headers.get(b"authorization") or b"").decode("latin-1").strip()
    if raw.lower().startswith("bearer "):
        from app.services.session_tokens import verify_token

        try:
            if verify_token(raw[7:].strip(), container.settings.session_token_secret, check_revoked=False):
                return True
        except Exception:
            pass
    return b"multipart/" in (headers.get(b"content-type") or b"") and any(
        headers.get(name) for name in (b"x-askodox-staff-session", b"x-askodox-staff-token", b"x-askodox-admin-key"))


def create_app() -> FastAPI:
    # On the real server the list of every address is nobody's business (full audit 2026-12-28); tests still read
    # `app.openapi()` directly.
    shut = {"docs_url": None, "redoc_url": None, "openapi_url": None} if on_real_server() else {}
    # strict_content_type: a newer FastAPI refuses JSON sent without its content type; phones, payment companies and old
    # links that send it so must keep working (full audit 2026-12-28).
    app = FastAPI(title="ASKODOX", version="2.0.0", strict_content_type=False, **shut)
    try:  # Telugu next to the server's English error sentences (owner 2026-12-04); never blocks start-up
        from app.services import error_words

        error_words.install(app)
    except Exception:
        pass
    from app.api.hands import video_busy
    from app.services.video_turns import Busy

    app.add_exception_handler(Busy, video_busy)

    container = UniversalCommerceAppContainer()
    from app.database.sqlite_defaults import pool_file

    pool_file(container.settings.database_path)  # its connections are used again instead of opened anew (audit 2026-12-28)
    try:  # AI usage metering (counts only) -> AI Credit rates from evidence; never blocks start-up
        from app.services import ai_usage_meter

        ai_usage_meter.install(container.settings.database_path)
    except Exception:
        pass
    from app.services import company_rest

    company_rest.install()  # an outside company that does not answer is not waited for again and again (audit 2026-12-28)
    try:  # test servers only (env ASKODOX_LOCK_WATCH): who holds the database write lock too long
        from app.database.sqlite_defaults import start_lock_watch

        start_lock_watch(container.settings.database_path)
    except Exception:
        pass
    container.universal_document_service = UniversalDocumentService()
    container.scheduled_task_service = ScheduledTaskService(container.settings.database_path)
    meet_repository = PodxMeetRepository(container.settings.database_path)
    meet_runtime = PodxMeetRuntimeService(meet_repository, user_repository=container.user_repository)
    container.podx_meet_repository = meet_repository
    container.podx_meet_runtime_service = meet_runtime
    container.conversation_service = PodxMeetAwareConversationService(meet_runtime=meet_runtime, delegate=container.conversation_service)

    kyc_repository = DriverKYCRepository(container.settings.database_path)
    kyc_runtime = DriverKYCRuntimeService(kyc_repository, user_repository=container.user_repository)
    container.driver_kyc_repository = kyc_repository
    container.driver_kyc_runtime_service = kyc_runtime
    container.conversation_service = DriverKYCAwareConversationService(kyc_runtime=kyc_runtime, delegate=container.conversation_service)

    settlement_runtime = RideSettlementRuntimeService(
        delegate=container.conversation_service,
        ride_repository=container.ride_repository,
        whatsapp_service=container.whatsapp_service,
        user_repository=container.user_repository,
    )
    container.ride_settlement_runtime_service = settlement_runtime
    container.ride_settlement_repository = settlement_runtime.settlements
    container.conversation_service = settlement_runtime

    observability_repository = ConversationObservabilityRepository(container.settings.database_path)
    category_brain = UniversalCategoryFlowBrain()
    orchestrator = NaturalConversationOrchestrator(
        delegate=container.conversation_service,
        observability_repository=observability_repository,
        category_brain=category_brain,
        handlers={
            "RIDE": settlement_runtime,
            "KYC": kyc_runtime,
            "MEET": meet_runtime,
            "EVENT": container.event_master_runtime_service,
            "APPOINTMENT": container.appointment_service,
            "PRODUCT": container.product_buyer_runtime_service,
            "SERVICE": container.base_conversation_service,
            "JOB": container.base_conversation_service,
            "LEDGER": getattr(container.conversation_service, "ledger_runtime", None),
        },
    )
    session_registry = getattr(container.base_conversation_service, "session_registry", None)
    profile_essentials = ProgressiveRoleProfileEssentialsService(container.user_repository)
    role_attachment = DynamicRoleProfileAttachmentService(
        delegate=orchestrator,
        category_brain=category_brain,
        user_repository=container.user_repository,
        profile_essentials=profile_essentials,
        session_registry=session_registry,
    )
    profile_summary = UniversalProfileSummaryService(
        delegate=role_attachment,
        user_repository=container.user_repository,
        marketplace_repository=container.marketplace_repository,
    )
    container.universal_category_flow_brain = category_brain
    container.conversation_observability_repository = observability_repository
    container.natural_conversation_orchestrator = orchestrator
    container.progressive_role_profile_essentials_service = profile_essentials
    container.dynamic_role_profile_attachment_service = role_attachment
    container.universal_profile_summary_service = profile_summary

    monitoring = AdminMonitoringService(container.settings.database_path)
    admin_runtime = AdminMonitoringRuntimeService(monitoring=monitoring, delegate=profile_summary)
    container.admin_monitoring_service = monitoring
    container.admin_monitoring_runtime_service = admin_runtime

    onboarding = MultilingualOnboardingService(
        delegate=container.base_conversation_service,
        session_registry=session_registry,
    )
    container.multilingual_onboarding_service = onboarding

    app_flow = EndToEndAppFlowService(
        inner_service=admin_runtime,
        base_conversation=onboarding,
        response_commands=container.universal_response_command_service,
    )
    container.end_to_end_app_flow_service = app_flow

    fresh_test = FreshTestResetService(
        delegate=app_flow,
        user_repository=container.user_repository,
        session_registry=session_registry,
    )
    container.fresh_test_reset_service = fresh_test

    correction = UniversalCorrectionService(
        delegate=fresh_test,
        user_repository=container.user_repository,
        session_registry=session_registry,
    )
    container.universal_correction_service = correction

    domain_guard = DomainComplaintPreventionService(
        delegate=correction,
        category_brain=category_brain,
        observability_repository=observability_repository,
    )
    container.domain_complaint_prevention_service = domain_guard

    quality_guard = RuntimeComplaintPreventionService(
        delegate=domain_guard,
        category_brain=category_brain,
        observability_repository=observability_repository,
    )
    container.runtime_complaint_prevention_service = quality_guard

    web_provider = BraveWebSearchProvider(
        api_key=container.settings.brave_search_api_key,
        timeout_seconds=container.settings.brave_search_timeout_seconds,
        country=getattr(container.settings, "search_country", "IN"),
    )
    # Live research uses the same chain as discovery (Serper first when
    # configured, then Brave); built just below, read at call time.
    from app.services.search_cache import SearchCache

    def _live_search(query: str, limit: int):
        return (getattr(container, "web_search_chain", None) or web_provider)(query, limit)

    # Speed fix 6 (owner 2026-12-10): the same public search within 15 minutes is answered from memory.
    live_research = OASATLiveResearchService(SearchCache(
        _live_search,
        fresh=lambda: not getattr(getattr(container, "web_search_chain", None) or web_provider, "last_stale_at", None)))
    deep_research = OASATDeepResearchService(live_research)
    research_aware = LiveResearchAwareConversationService(
        delegate=quality_guard,
        research_service=live_research,
        deep_research_service=deep_research,
    )
    container.brave_web_search_provider = web_provider
    try:  # last REAL answer per query, used (labelled stale) while Brave is down
        from app.services.brave_web_search_provider import LastGoodStore

        web_provider.attach_store(LastGoodStore(container.settings.database_path))
    except Exception:
        pass
    # Discovery searches the web through a CHAIN: Brave first, then Google
    # Programmable Search when configured -- one provider out of credit
    # never empties online results on its own.
    from app.services.web_search_chain import build_chain

    container.web_search_chain = build_chain(web_provider, country=getattr(container.settings, "search_country", "IN"))
    # Nearby offline shops for chat results and Explore (Places text search).
    container.google_maps_service = GoogleMapsService(api_key=container.settings.google_maps_api_key)
    container.oasat_live_research_service = live_research
    container.oasat_deep_research_service = deep_research
    container.live_research_aware_conversation_service = research_aware

    universal_ai = UniversalAIAssistantService(
        delegate=research_aware,
        api_key=container.settings.gemini_api_key,
        model=container.settings.gemini_text_model,
        openai_api_key=container.settings.openai_api_key,
        openai_model=container.settings.openai_text_model,
        anthropic_api_key=getattr(container.settings, "anthropic_api_key", ""),
        anthropic_model=getattr(container.settings, "anthropic_text_model", ""),
        anthropic_reasoning_model=getattr(container.settings, "anthropic_reasoning_model", ""),
        research_service=live_research,
        deep_research_service=deep_research,
    )
    container.universal_ai_assistant_service = universal_ai

    user_memory_repository = UserMemoryRepository(container.settings.database_path)
    user_memory_service = UserMemoryService(user_memory_repository)
    container.user_memory_repository = user_memory_repository
    container.user_memory_service = user_memory_service

    conversation_os_ledger = ConversationTurnLedgerRepository(container.settings.database_path)
    conversation_os = ConversationOSRuntimeService(
        delegate=universal_ai,
        ledger_repository=conversation_os_ledger,
        request_extractor=None,
        user_memory_service=user_memory_service,
        live_lead_service=getattr(container, "local_live_lead_service", None),
        decision_discovery_service=DecisionDiscoveryService(container.universal_category_flow_brain),
        channel="in_app",
    )
    container.conversation_turn_ledger_repository = conversation_os_ledger
    container.conversation_os_runtime_service = conversation_os

    customer_response_policy = CustomerFacingResponsePolicy(
        delegate=conversation_os,
        ledger_repository=conversation_os_ledger,
    )
    container.customer_facing_response_policy = customer_response_policy
    container.conversation_service = customer_response_policy

    # WhatsApp is a secondary support-only channel. The webhook's first text
    # dispatch is easy_job_command_service; replacing that one webhook-only
    # dependency with a deterministic support gate prevents WhatsApp from
    # entering job, insurance, commerce, ride, or general ASKODOX AI flows.
    # Full support Case ID/admin-history sync remains a Point 51 requirement.
    container.whatsapp_support_only_gate = WhatsAppSupportOnlyGate()
    container.easy_job_command_service = container.whatsapp_support_only_gate

    app.state.container = container
    # Staff pages: a person's stored code goes out under the server's secret and comes back open (full audit 2026-12-28).
    from app.api.staff_codes import StaffCodesMiddleware

    app.add_middleware(StaffCodesMiddleware)
    app.add_middleware(RequestObservabilityMiddleware)
    # Live refresh for open shop pages: a successful shop write says "something changed" (speed fix 5).
    from app.api.shop_changes_middleware import ShopChangesMiddleware

    app.add_middleware(ShopChangesMiddleware)
    app.add_middleware(AppointmentLocationMiddleware, container=container)
    # Outermost: binds the signed-in user for the per-user AI usage meter (owner 2026-11-24, trial meter).
    from app.api.ai_usage_user_middleware import AiUsageUserMiddleware

    app.add_middleware(AiUsageUserMiddleware, container=container)
    # In front of everything: how big a request may be, and the words that keep a browser careful (full audit 2026-12-28).
    from app.api.body_limit import BodyLimitMiddleware
    from app.api.hands import HandsMiddleware
    from app.api.safe_headers import SafeHeadersMiddleware

    app.add_middleware(HandsMiddleware, signed_in=lambda headers: _known_sender(container, headers))  # quick work always finds a free hand (full audit 2026-12-28)
    app.add_middleware(BodyLimitMiddleware, signed_in=lambda headers: _known_sender(container, headers))
    app.add_middleware(SafeHeadersMiddleware)
    # Made here, not on the first request: it creates its tables (owner 2026-12-16, usage report).
    from app.services.usage_report import usage_report

    usage_report(container)
    # Browser-hosted Command Center (Flutter web) calls this API cross-origin.
    # Opt-in only: without ADMIN_WEB_ORIGINS nothing changes. Credentials are
    # headers (owner key / staff token), never cookies, so no CSRF exposure.
    admin_web_origins = [o.strip() for o in os.getenv("ADMIN_WEB_ORIGINS", "").split(",") if o.strip()]
    # The iPhone web app (owner 2026-12-14: no App Store yet, so iPhones use the app from Safari at askodox.com/app/)
    # calls this API from askodox.com like the Android app does. Same rule as above: sign-in travels in headers, never
    # cookies, so allowing our own site's origin opens no CSRF path. "none" turns it off.
    app_web_origins = [o.strip() for o in os.getenv("ASKODOX_APP_WEB_ORIGINS",
                                                    "https://askodox.com,https://www.askodox.com").split(",")
                       if o.strip() and o.strip().lower() != "none"]
    if app_web_origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=list(dict.fromkeys(admin_web_origins + app_web_origins)),
            allow_credentials=False,
            allow_methods=["*"],
            allow_headers=["*"],
            # the app reads its own answer headers (voice engine, retry hints) on the web too
            expose_headers=["*"],
            max_age=600,
        )
    elif admin_web_origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=admin_web_origins,
            allow_credentials=False,
            allow_methods=["GET", "POST", "PUT", "PATCH"],
            allow_headers=["Content-Type", "Accept", "Authorization", "X-ASKODOX-Admin-Key", "X-ASKODOX-Staff-Token"],
        )
    app.include_router(health_router)
    app.include_router(meta_oauth_router)
    app.include_router(onboarding_auth_router)
    app.include_router(webhook_router)
    app.include_router(debug_router)
    app.include_router(in_app_assistant_router)
    app.include_router(support_admin_router)
    app.include_router(command_center_router)
    app.include_router(db_backup_router)
    app.include_router(test_reset_router)
    from app.api.routes.affiliate_catalog import router as affiliate_catalog_router

    app.include_router(affiliate_catalog_router)
    from app.api.routes.affiliate_hub import router as affiliate_hub_router

    app.include_router(affiliate_hub_router)
    from app.api.routes.smart_entry import router as smart_entry_router

    app.include_router(smart_entry_router)
    from app.api.routes.affiliate_catalog import public_router as content_router

    app.include_router(content_router)
    from app.api.routes.demand_advisor import router as demand_advisor_router

    app.include_router(demand_advisor_router)
    from app.api.routes.result_contract import router as result_contract_router

    app.include_router(result_contract_router)
    from app.api.routes.config_tools import router as config_tools_router

    app.include_router(config_tools_router)
    from app.api.routes.inbox import router as inbox_router

    app.include_router(inbox_router)
    from app.api.routes.web_chat import router as web_chat_router

    app.include_router(web_chat_router)
    app.include_router(admin_web_router)
    app.include_router(in_app_deal_router)
    app.include_router(vision_router)
    app.include_router(documents_router)
    app.include_router(scheduled_tasks_router)
    app.include_router(discover_router)
    app.include_router(product_search_router)
    app.include_router(product_catalog_admin_router)
    app.include_router(product_catalog_self_service_router)
    app.include_router(orders_router)
    from app.api.routes.account_privacy import deleted_before, router as account_privacy_router
    from app.services import session_tokens

    app.include_router(account_privacy_router)
    from app.api.routes.data_notices import router as data_notices_router

    app.include_router(data_notices_router)
    from app.api.routes.rights_help import router as rights_help_router

    app.include_router(rights_help_router)
    from app.api.routes.money_study import router as money_study_router

    app.include_router(money_study_router)
    # Sessions of a deleted account stop working everywhere at once.
    # ... and so do sessions of an account blocked in the Command Center.
    from app.api.routes.platform import revocation_check

    from app.api.routes.auth_session import logged_out, router as auth_session_router

    app.include_router(auth_session_router)
    # ... and a session the user signed out of (that session only).
    app.state.watch_sessions = lambda: session_tokens.set_revocation_check(revocation_check(
        container, lambda db, user_id, issued_at: deleted_before(db, user_id, issued_at)
        or logged_out(db, user_id, issued_at)))
    app.state.watch_sessions()
    from app.api.routes.growth import admin_router as growth_admin_router, router as growth_router

    app.include_router(growth_router)
    app.include_router(growth_admin_router)
    from app.api.routes.radio import admin_router as radio_admin_router, router as radio_router

    app.include_router(radio_router)
    app.include_router(radio_admin_router)
    from app.api.routes.talk import admin_router as talk_admin_router, router as talk_router

    app.include_router(talk_router)
    app.include_router(talk_admin_router)
    from app.api.routes.work_team import router as work_team_router

    app.include_router(work_team_router)
    from app.api.routes.push_admin import admin_router as push_admin_router

    app.include_router(push_admin_router)
    from app.api.routes.billing import admin_router as billing_admin_router, router as billing_router

    app.include_router(billing_router)
    app.include_router(billing_admin_router)
    from app.api.routes.billing import page_router as billing_page_router

    app.include_router(billing_page_router)
    from app.api.routes.integration_wizard import admin_router as integration_wizard_router

    app.include_router(integration_wizard_router)
    from app.api.routes.kyc import admin_router as kyc_admin_router, router as kyc_router

    app.include_router(kyc_router)
    app.include_router(kyc_admin_router)
    from app.api.routes.commissions import admin_router as commissions_admin_router

    app.include_router(commissions_admin_router)
    _redact_access_log_tokens()
    from app.api.routes.attachments import router as attachments_router
    from app.api.routes.partners import admin_router as partners_admin_router, router as partners_router

    app.include_router(attachments_router)
    from app.api.routes.image_studio import router as image_studio_router

    app.include_router(image_studio_router)
    from app.api.routes.vision_inspect import router as vision_inspect_router

    app.include_router(vision_inspect_router)
    from app.api.routes.intelligence import router as intelligence_router

    app.include_router(intelligence_router)
    from app.api.routes.app_files import router as app_files_router

    app.include_router(app_files_router)
    from app.api.routes.devices import router as devices_router

    app.include_router(devices_router)
    from app.api.routes.pos import router as pos_router

    app.include_router(pos_router)
    from app.api.routes.pos import pay_page_router as pos_pay_page_router

    app.include_router(pos_pay_page_router)
    from app.api.routes.pos_frontdesk import router as pos_frontdesk_router

    app.include_router(pos_frontdesk_router)
    from app.api.routes.pos_work import router as pos_work_router

    app.include_router(pos_work_router)
    from app.api.routes.service_orders import router as service_orders_router

    app.include_router(service_orders_router)
    from app.api.routes.marketplace_people import (admin_router as people_posts_admin_router,
                                                   router as marketplace_people_router)

    app.include_router(marketplace_people_router)  # owner 2026-12-11: prescriptions, people's posts, directory
    app.include_router(people_posts_admin_router)
    from app.api.routes.pos_delivery import router as pos_delivery_router

    app.include_router(pos_delivery_router)
    from app.api.routes.change_money import router as change_money_router

    app.include_router(change_money_router)  # owner 2026-12-25: the note at order time, the change at the door
    from app.api.routes.fair_deal import admin_router as fair_admin_router, router as fair_router

    app.include_router(fair_router)  # owner 2026-12-25: late / broken / bad -> keep it and pay less
    app.include_router(fair_admin_router)
    from app.api.routes.call_back import router as call_back_router
    from app.api.routes.order_care import admin_router as care_admin_router, router as care_router

    app.include_router(care_router)  # owner 2026-12-26: a trouble about an order stays open until it is settled
    app.include_router(care_admin_router)
    from app.api.routes.commerce_chief import admin_router as chief_router

    app.include_router(chief_router)
    app.include_router(call_back_router)
    from app.api.routes.pos_returns import router as pos_returns_router

    app.include_router(pos_returns_router)
    from app.api.routes.camera_work import router as camera_work_router

    app.include_router(camera_work_router)
    from app.api.routes.pos_returns import page_router as pos_return_pages_router

    app.include_router(pos_return_pages_router)
    from app.api.routes.pos_pack_check import router as pos_pack_check_router

    app.include_router(pos_pack_check_router)
    from app.api.routes.pos_bargain import router as pos_bargain_router

    app.include_router(pos_bargain_router)
    from app.api.routes.workforce import router as workforce_router

    app.include_router(workforce_router)
    from app.api.routes.pos_frontdesk import bill_page_router as pos_bill_page_router

    app.include_router(pos_bill_page_router)
    from app.api.routes.shop_links import page_router as shop_link_page_router
    from app.api.routes.shop_links import router as shop_links_router

    app.include_router(shop_links_router)
    app.include_router(shop_link_page_router)
    from app.api.routes.pos_print import router as pos_print_router

    app.include_router(pos_print_router)  # QR print (owner 2026-12-13), flag print.enabled
    from app.api.routes.pos_print_web import router as pos_print_web_router

    app.include_router(pos_print_web_router)  # QR print web pages (/s/{slug}/print*, /print), piece 2
    from app.api.routes.shop_follows import router as shop_follows_router

    app.include_router(shop_follows_router)
    from app.api.routes.family_lists import router as family_lists_router

    app.include_router(family_lists_router)
    from app.api.routes.assisted_services import admin_router as assisted_services_admin_router
    from app.api.routes.assisted_services import router as assisted_services_router

    app.include_router(assisted_services_router)
    app.include_router(assisted_services_admin_router)
    from app.api.routes.followups import router as followups_router

    app.include_router(followups_router)
    from app.api.routes.hospital import router as hospital_router

    app.include_router(hospital_router)
    from app.api.routes.body_view_page import router as body_view_router

    app.include_router(body_view_router)
    from app.api.routes.notices import router as notices_router

    app.include_router(notices_router)
    from app.api.routes.real_cost import router as real_cost_router

    app.include_router(real_cost_router)
    from app.api.routes.payment_methods import router as payment_methods_router

    app.include_router(payment_methods_router)
    from app.api.routes.ai_credits import admin_router as ai_credits_admin_router
    from app.api.routes.ai_credits import router as ai_credits_router

    app.include_router(ai_credits_router)
    app.include_router(ai_credits_admin_router)
    from app.api.routes.shop_retention import admin_router as shop_retention_admin_router
    from app.api.routes.usage_report import router as usage_report_router
    from app.api.routes.users_and_cost import router as users_and_cost_router

    app.include_router(shop_retention_admin_router)
    app.include_router(usage_report_router)
    app.include_router(users_and_cost_router)
    from app.api.routes.app_counts import router as app_counts_router

    app.include_router(app_counts_router)
    from app.api.routes.company_today import router as company_today_router

    app.include_router(company_today_router)
    from app.api.routes.own_bills import router as own_bills_router

    app.include_router(own_bills_router)
    from app.api.routes.company_agents import router as company_agents_router

    app.include_router(company_agents_router)
    from app.api.routes.answer_checks import router as answer_checks_router

    app.include_router(answer_checks_router)
    from app.api.routes.company_meeting import faces as company_meeting_faces, router as company_meeting_router

    app.include_router(company_meeting_router)
    app.include_router(company_meeting_faces)
    # ONDC buyer app (owner 2026-12-19; design docs/designs/ondc-buyer/): off until ASKODOX_ONDC_MODE says otherwise.
    from app.api.routes.ondc import admin_router as ondc_admin_router, protocol_router as ondc_protocol_router
    from app.api.routes.ondc import router as ondc_router

    app.include_router(ondc_protocol_router)
    app.include_router(ondc_router)
    app.include_router(ondc_admin_router)
    from app.api.routes.automations import admin_router as automations_admin_router, router as automations_router

    app.include_router(automations_router)
    from app.api.routes.home_for_you import router as home_for_you_router

    app.include_router(home_for_you_router)
    from app.api.routes.paper_vault import router as paper_vault_router
    from app.api.routes.due_reminders import router as due_reminders_router

    app.include_router(paper_vault_router)
    app.include_router(due_reminders_router)  # owner 2026-12-11: document due-date reminders
    from app.api.routes.buyer_cart import admin_router as escrow_admin_router, router as buyer_cart_router
    from app.api.routes.buyer_cart import page_router as safe_pay_page_router

    app.include_router(buyer_cart_router)  # owner 2026-12-11: one cart from many shops + safe pay (partner)
    app.include_router(escrow_admin_router)
    app.include_router(safe_pay_page_router)  # hosted Razorpay checkout for safe pay (flag payments.escrow, OFF)
    from app.api.routes.cash_count import router as cash_count_router

    app.include_router(cash_count_router)
    from app.api.routes.auto_dub import router as auto_dub_router

    app.include_router(auto_dub_router)
    from app.api.routes.photo_count import router as photo_count_router

    app.include_router(photo_count_router)
    from app.api.routes.ask_links import router as ask_links_router
    from app.api.routes.face_talk import router as face_talk_router

    app.include_router(ask_links_router)
    app.include_router(face_talk_router)
    from app.api.routes.app_calls import router as app_calls_router

    app.include_router(app_calls_router)
    app.include_router(automations_admin_router)
    from app.api.routes.guide_session import admin_router as guide_session_admin_router, router as guide_session_router

    app.include_router(guide_session_router)
    app.include_router(guide_session_admin_router)
    from app.api.routes.page_feedback import admin_router as page_feedback_admin_router, router as page_feedback_router

    app.include_router(page_feedback_router)
    app.include_router(page_feedback_admin_router)
    from app.api.routes.outbound_clicks import admin_router as outbound_admin_router, router as outbound_router

    app.include_router(outbound_router)
    app.include_router(outbound_admin_router)
    from app.api.routes.signup_interview import router as signup_interview_router

    app.include_router(signup_interview_router)
    from app.api.routes.app_words import router as app_words_router

    app.include_router(app_words_router)
    from app.api.routes.flow_asks import router as flow_asks_router

    app.include_router(flow_asks_router)
    from app.api.routes.early_access_unlocks import router as early_access_unlocks_router

    app.include_router(early_access_unlocks_router)
    from app.api.routes.paymail import router as paymail_router

    app.include_router(paymail_router)
    from app.api.routes.payment_shapes import router as payment_shapes_router

    app.include_router(payment_shapes_router)
    from app.api.routes.write_for_app import router as write_for_app_router

    app.include_router(write_for_app_router)
    from app.api.routes.mentor import router as mentor_router

    app.include_router(mentor_router)
    # Reel Machine (owner 2026-12-07): schedule -> the reel gets ready by itself -> yes -> it goes out.
    from app.api.routes.reel_machine import router as reel_machine_router

    app.include_router(reel_machine_router)
    from app.api.routes.eye_reports import router as eye_reports_router

    app.include_router(eye_reports_router)
    from app.api.routes.shop_retention import guide_admin_router

    app.include_router(guide_admin_router)
    from app.api.routes.screen_guide import admin_router as screen_guide_admin_router, router as screen_guide_router

    app.include_router(screen_guide_router)
    app.include_router(screen_guide_admin_router)
    from app.api.routes.owner_os import admin_router as owner_os_admin_router, router as owner_os_router

    app.include_router(owner_os_router)
    from app.api.routes.phone_test_download import router as phone_test_download_router

    app.include_router(phone_test_download_router)
    from app.api.routes.dispatch import admin_router as dispatch_admin_router, page_router as ride_share_pages, router as dispatch_router

    app.include_router(dispatch_router)  # owner 2026-12-01: AI dispatcher + live trip + outside apps + join invite
    app.include_router(dispatch_admin_router)
    app.include_router(ride_share_pages)  # askodox.com/r/<token> = a ride shared with family
    from app.api.routes.delivery import admin_router as delivery_admin_router, router as delivery_router

    app.include_router(delivery_router)
    app.include_router(delivery_admin_router)
    from app.api.routes.native_video import router as native_video_router

    app.include_router(native_video_router)
    from app.api.routes.taxonomy import router as taxonomy_router

    app.include_router(taxonomy_router)
    from app.api.routes.video_commerce import router as video_commerce_router

    app.include_router(video_commerce_router)
    app.include_router(owner_os_admin_router)
    from app.api.routes.catalogue import router as catalogue_router
    from app.api.routes.business_creations import router as business_creations_router
    from app.api.routes.profile_memory import router as profile_memory_router
    from app.api.routes.conversation_backup import router as conversation_backup_router
    from app.api.routes.profile import router as profile_router

    app.include_router(catalogue_router)
    app.include_router(business_creations_router)
    app.include_router(profile_memory_router)  # before /api/me/profile: its own prefix
    app.include_router(conversation_backup_router)  # chat history survives reinstall
    app.include_router(profile_router)
    from app.api.routes.benefits import admin_router as benefits_admin_router, router as benefits_router

    app.include_router(benefits_router)
    app.include_router(benefits_admin_router)
    from app.api.routes.sponsored import admin_router as sponsored_admin_router, router as sponsored_router

    app.include_router(sponsored_router)
    app.include_router(sponsored_admin_router)

    app.include_router(partners_router)
    app.include_router(partners_admin_router)
    from app.api.routes.platform import admin_router as platform_admin_router, router as platform_router

    app.include_router(platform_router)
    app.include_router(platform_admin_router)
    from app.api.routes.social_dm import router as social_dm_router

    app.include_router(social_dm_router)
    from app.api.routes.staff_workspace import router as staff_workspace_router
    from app.api.routes.early_access import router as early_access_router
    from app.api.routes.staff_workspace_page import router as staff_workspace_page_router
    from app.api.routes.product_pages import router as product_pages_router

    app.include_router(staff_workspace_router)
    from app.api.routes.studio import router as studio_router

    app.include_router(studio_router)
    from app.api.routes.youtube_oauth import router as youtube_oauth_router

    app.include_router(youtube_oauth_router)
    app.include_router(early_access_router)
    from app.api.routes.test_mode import router as test_mode_router

    app.include_router(test_mode_router)
    from app.api.routes.test_runs import router as test_runs_router

    app.include_router(test_runs_router)
    # Owner 2026-12-24: Claude is the seller, the tester is the buyer (a demo shop, no fixed cards before the checkout).
    from app.api.routes.shopkeeper_talk import router as shopkeeper_talk_router

    app.include_router(shopkeeper_talk_router)
    # Owner 2026-12-25: one photo of a saree -> turned by a finger, with the seller's voice; the buyer sees it on herself.
    from app.api.routes.cloth_view import router as cloth_view_router

    app.include_router(cloth_view_router)
    from app.api.routes.turn_view import router as turn_view_router

    app.include_router(turn_view_router)
    # Owner 2026-12-16: the month plans of a shop (off until he switches them on).
    from app.api.routes.shop_plans import admin_router as shop_plans_admin_router
    from app.api.routes.shop_plans import router as shop_plans_router

    app.include_router(shop_plans_router)
    app.include_router(shop_plans_admin_router)
    from app.api.routes.availability import router as availability_router

    app.include_router(availability_router)
    app.include_router(staff_workspace_page_router)
    app.include_router(product_pages_router)
    from app.api.routes.finance_items import router as finance_items_router

    app.include_router(finance_items_router)
    from app.api.routes.camera_study import router as camera_study_router

    app.include_router(camera_study_router)
    from app.api.routes.shop_cameras import router as shop_cameras_router

    app.include_router(shop_cameras_router)
    # Owner 2026-12-18: camera trial -- a 2-3 day look with the shop's yes, a report, an estimate, a setup plan.
    from app.api.routes.camera_trial import router as camera_trial_router

    app.include_router(camera_trial_router)
    # Owner 2026-12-18: camera jobs -- each person's camera work goes to their own phone (yes / no / stop).
    from app.api.routes.camera_jobs import router as camera_jobs_router

    app.include_router(camera_jobs_router)
    # Owner 2026-12-10: camera eyes -- the shop's spare phone counts / reads the scale / guards at night itself.
    from app.api.routes.camera_eyes import router as camera_eyes_router

    app.include_router(camera_eyes_router)
    # Owner 2026-12-11: camera AI at home -- pair a listening phone, fixed alerts (baby cry, fall, sounds).
    from app.api.routes.camera_ai import router as camera_ai_router

    app.include_router(camera_ai_router)
    # The talking friend (owner 2026-12-12, docs/designs/askodox-buddy).
    from app.api.routes.buddy import router as buddy_router

    app.include_router(buddy_router)
    from app.api.routes.pet_videos import router as pet_videos_router

    app.include_router(pet_videos_router)  # owner 2026-12-17, docs/designs/own-pet-videos
    from app.api.routes.shop_autosetup import router as shop_autosetup_router

    app.include_router(shop_autosetup_router)
    # Owner 2026-12-04: Skill Engine -- ASKODOX makes the missing tool itself; the person says yes / no / stop.
    from app.api.routes.skills import admin_router as skills_admin_router
    from app.api.routes.skills import router as skills_router

    app.include_router(skills_router)
    app.include_router(skills_admin_router)
    from app.api.routes.app_integrity import admin_router as app_integrity_admin_router
    from app.api.routes.app_integrity import router as app_integrity_router

    app.include_router(app_integrity_router)
    app.include_router(app_integrity_admin_router)
    from app.api.routes.admin_console import router as admin_console_router

    app.include_router(admin_console_router)

    # Persist external API usage per day (Admin "API usage", cost estimate).
    try:
        from app.api.routes.growth import growth
        from app.services import external_call_budget

        external_call_budget.set_sink(growth(container).record_usage)
    except Exception:
        pass

    @app.on_event("shutdown")
    def shutdown_event() -> None:
        try:
            from app.services.shop_changes import shop_changes

            shop_changes().close()  # answer waiting shop pages now, so a deploy is not held for 25 s
        except Exception:
            pass
        container.close()

    return app


def _redact_access_log_tokens() -> None:
    """Partner postback URLs carry ?token=..., hosted payment links ?t=..., older apps a whole phone number: the access
    log never shows any of them (log_safety.py is the one place)."""
    from app.services import log_safety

    log_safety.install()
