import logging
import time
import hmac
from typing import Any, Optional

from fastapi import APIRouter, BackgroundTasks, HTTPException, Query, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import PlainTextResponse

from app.api.routes.webhook import (
    _process_user_text,
    _send_spoken_reply,
    receive_webhook as legacy_receive_webhook,
    visible_log,
)
from app.services.webhook_recovery_service import WebhookRecoveryService
from app.whatsapp.payload_parser import (
    extract_audio_messages,
    extract_delivery_statuses,
    extract_document_messages,
    extract_image_messages,
    extract_location_messages,
    extract_text_messages,
)

router = APIRouter(tags=["WhatsApp"])
logger = logging.getLogger("podx.whatsapp.fast_webhook")

VOICE_ACK_TEXT = "🎙️ మీ voice అందింది. అర్థం చేసుకుంటున్నాను..."
IMAGE_ACK_TEXT = "📷 మీ photo అందింది. అర్థం చేసుకుంటున్నాను..."
DOCUMENT_ACK_TEXT = "📄 మీ document అందింది. అర్థం చేసుకుంటున్నాను..."


def _elapsed_ms(started_at: float) -> int:
    return max(0, round((time.perf_counter() - started_at) * 1000))


def _safe_text_send(container, recipient_mobile: str, message: str, stage: str) -> dict:
    """Keep one WhatsApp send failure from aborting the rest of a media reply."""
    try:
        return container.whatsapp_service.send_text_message(
            recipient_mobile=recipient_mobile,
            message=message,
        )
    except Exception as error:
        visible_log(
            f"WHATSAPP FAST TEXT SEND ERROR: stage={stage} recipient={recipient_mobile} "
            f"error={type(error).__name__}: {error}"
        )
        return {"success": False, "status": "TEXT_SEND_EXCEPTION", "error": str(error)}


def _safe_spoken_reply(container, recipient_mobile: str, reply_text: str) -> dict:
    """Voice failure must never invalidate an already-created text response."""
    try:
        return _send_spoken_reply(container, recipient_mobile, reply_text)
    except Exception as error:
        visible_log(
            f"PODX VOICE REPLY ISOLATED ERROR: sender={recipient_mobile} "
            f"error={type(error).__name__}: {error}"
        )
        return {"success": False, "status": "VOICE_REPLY_EXCEPTION", "error": str(error)}


def _recover(container, incoming, kind: str) -> dict:
    result = WebhookRecoveryService.send(
        container.whatsapp_service,
        getattr(incoming, "sender_mobile", ""),
        kind,
    )
    visible_log(
        f"WHATSAPP RECOVERY NOTICE: kind={kind} sender={getattr(incoming, 'sender_mobile', '')} "
        f"success={bool(result.get('success'))}"
    )
    return result


def _process_audio_background(container, incoming) -> None:
    total_started = time.perf_counter()
    request_id = getattr(incoming, "provider_message_id", "unknown")
    transcript = None
    try:
        stage_started = time.perf_counter()
        media_result = container.whatsapp_service.download_media(incoming.media_id)
        visible_log(
            f"VOICE LATENCY: id={request_id} stage=media_download ms={_elapsed_ms(stage_started)} success={bool(media_result.get('success'))}"
        )
        if not media_result.get("success"):
            reply_text = "🎙️ మీ voice message తీసుకోలేకపోయాను. దయచేసి చిన్న voice note మళ్లీ పంపండి లేదా textలో పంపండి."
        else:
            stage_started = time.perf_counter()
            transcription = container.voice_assistant_service.transcribe(
                audio_bytes=media_result["content"],
                mime_type=media_result.get("mime_type") or incoming.mime_type,
            )
            visible_log(
                f"VOICE LATENCY: id={request_id} stage=stt ms={_elapsed_ms(stage_started)} success={bool(transcription.get('success'))} path={transcription.get('transcription_path') or 'unknown'} status={transcription.get('status')}"
            )
            if not transcription.get("success"):
                reply_text = "🎙️ మీ మాట స్పష్టంగా అర్థం కాలేదు. దయచేసి మళ్లీ చిన్నగా చెప్పండి లేదా textలో పంపండి."
            else:
                transcript = container.voice_assistant_service.normalize_spoken_choice(transcription["transcript"])
                visible_log(f"VOICE TRANSCRIPT: sender={incoming.sender_mobile} transcript={transcript}")
                stage_started = time.perf_counter()
                reply_text = _process_user_text(container, incoming.sender_mobile, transcript)
                visible_log(f"VOICE LATENCY: id={request_id} stage=conversation ms={_elapsed_ms(stage_started)}")

        stage_started = time.perf_counter()
        send_result = _safe_text_send(
            container,
            recipient_mobile=incoming.sender_mobile,
            message=reply_text,
            stage="voice_final_text",
        )
        visible_log(
            f"VOICE LATENCY: id={request_id} stage=text_send ms={_elapsed_ms(stage_started)} success={bool(send_result.get('success'))} total_to_text_ms={_elapsed_ms(total_started)}"
        )
        if transcript is not None:
            stage_started = time.perf_counter()
            voice_result = _safe_spoken_reply(container, incoming.sender_mobile, reply_text)
            visible_log(
                f"VOICE LATENCY: id={request_id} stage=tts_send ms={_elapsed_ms(stage_started)} success={bool(voice_result.get('success'))} total_ms={_elapsed_ms(total_started)}"
            )
    except Exception as error:
        visible_log(f"WHATSAPP BACKGROUND AUDIO ERROR: {type(error).__name__}: {error}")
        _recover(container, incoming, "audio")


def _process_image_background(container, incoming) -> None:
    total_started = time.perf_counter()
    request_id = getattr(incoming, "provider_message_id", "unknown")
    try:
        stage_started = time.perf_counter()
        media_result = container.whatsapp_service.download_media(incoming.media_id)
        visible_log(
            f"IMAGE LATENCY: id={request_id} stage=media_download ms={_elapsed_ms(stage_started)} success={bool(media_result.get('success'))}"
        )
        if not media_result.get("success"):
            reply_text = "📷 Photo download కాలేదు. దయచేసి image మళ్లీ పంపండి."
        else:
            content = media_result.get("content") or b""
            if len(content) > 12 * 1024 * 1024:
                reply_text = "📷 Photo size చాలా పెద్దగా ఉంది. చిన్న/compressed photo లేదా screenshot పంపండి."
            else:
                stage_started = time.perf_counter()
                reply_text = container.catering_menu_ai_service.process_media(
                    sender_mobile=incoming.sender_mobile,
                    content=content,
                    mime_type=media_result.get("mime_type") or incoming.mime_type or "image/jpeg",
                    media_ref=incoming.media_id,
                    caption=incoming.caption,
                )
                if reply_text is None:
                    reply_text = container.product_buyer_runtime_service.price_list_ai.process_media(
                        sender_mobile=incoming.sender_mobile,
                        content=content,
                        mime_type=media_result.get("mime_type") or incoming.mime_type or "image/jpeg",
                        media_ref=incoming.media_id,
                        caption=incoming.caption,
                    )
                if reply_text is None:
                    reply_text = container.universal_image_service.process_image(
                        sender_mobile=incoming.sender_mobile,
                        image_bytes=content,
                        mime_type=media_result.get("mime_type") or incoming.mime_type,
                        media_ref=incoming.media_id,
                        caption=incoming.caption,
                    )
                visible_log(f"IMAGE LATENCY: id={request_id} stage=ai_match ms={_elapsed_ms(stage_started)}")
        stage_started = time.perf_counter()
        send_result = _safe_text_send(
            container,
            recipient_mobile=incoming.sender_mobile,
            message=reply_text,
            stage="image_final_text",
        )
        visible_log(
            f"IMAGE LATENCY: id={request_id} stage=text_send ms={_elapsed_ms(stage_started)} success={bool(send_result.get('success'))} total_ms={_elapsed_ms(total_started)}"
        )
    except Exception as error:
        visible_log(f"WHATSAPP BACKGROUND IMAGE ERROR: {type(error).__name__}: {error}")
        _recover(container, incoming, "image")


def _process_document_background(container, incoming) -> None:
    total_started = time.perf_counter()
    request_id = getattr(incoming, "provider_message_id", "unknown")
    try:
        stage_started = time.perf_counter()
        media_result = container.whatsapp_service.download_media(incoming.media_id)
        visible_log(
            f"DOCUMENT LATENCY: id={request_id} stage=media_download ms={_elapsed_ms(stage_started)} success={bool(media_result.get('success'))}"
        )
        if not media_result.get("success"):
            reply_text = "📄 Document download కాలేదు. దయచేసి మళ్లీ పంపండి."
        else:
            content = media_result.get("content") or b""
            if len(content) > 16 * 1024 * 1024:
                reply_text = "📄 Document size చాలా పెద్దగా ఉంది. చిన్న PDF/menu file పంపండి."
            else:
                mime_type = media_result.get("mime_type") or incoming.mime_type or "application/pdf"
                reply_text = container.catering_menu_ai_service.process_media(
                    sender_mobile=incoming.sender_mobile,
                    content=content,
                    mime_type=mime_type,
                    media_ref=incoming.media_id,
                    caption=incoming.caption,
                    filename=incoming.filename,
                )
                if reply_text is None:
                    reply_text = container.product_buyer_runtime_service.price_list_ai.process_media(
                        sender_mobile=incoming.sender_mobile,
                        content=content,
                        mime_type=mime_type,
                        media_ref=incoming.media_id,
                        caption=incoming.caption,
                        filename=incoming.filename,
                    )
                if reply_text is None:
                    reply_text = "📄 ఈ documentలో supported Catering menu లేదా Business product price-list గుర్తించలేకపోయాను."
        send_result = _safe_text_send(
            container,
            recipient_mobile=incoming.sender_mobile,
            message=reply_text,
            stage="document_final_text",
        )
        visible_log(
            f"DOCUMENT LATENCY: id={request_id} stage=text_send success={bool(send_result.get('success'))} total_ms={_elapsed_ms(total_started)}"
        )
    except Exception as error:
        visible_log(f"WHATSAPP BACKGROUND DOCUMENT ERROR: {type(error).__name__}: {error}")
        _recover(container, incoming, "document")


@router.get("/webhook", response_class=PlainTextResponse)
def verify_webhook(
    request: Request,
    hub_mode: Optional[str] = Query(default=None, alias="hub.mode"),
    hub_verify_token: Optional[str] = Query(default=None, alias="hub.verify_token"),
    hub_challenge: Optional[str] = Query(default=None, alias="hub.challenge"),
):
    container = request.app.state.container
    expected = str(container.settings.whatsapp_webhook_verify_token or "")
    if (hub_mode == "subscribe" and expected and hub_verify_token is not None
            and hmac.compare_digest(hub_verify_token.encode(), expected.encode()) and hub_challenge is not None):
        visible_log("WHATSAPP WEBHOOK VERIFIED")
        return hub_challenge
    visible_log("WHATSAPP WEBHOOK VERIFICATION FAILED")
    raise HTTPException(status_code=403, detail="Webhook verification failed.")


def _signature_ok(container: Any, body: bytes, header: str) -> bool:
    """Meta signs every webhook: X-Hub-Signature-256 = sha256=HMAC_SHA256(app secret, raw body).
    On the real server a message without a right signature is refused, also when no app secret is set: anybody could
    write as any number before (full audit 2026-12-28; the GET check already refuses without its word). ASKODOX does
    not use WhatsApp now; to listen again put WHATSAPP_APP_SECRET (or the Command Center field)."""
    import hashlib
    import hmac

    from app.api.routes.platform import platform

    try:
        secret = platform(container).registry.secret("whatsapp_cloud", "app_secret")
    except Exception:
        secret = ""
    if not secret:
        from app.api.app_factory import on_real_server

        return not on_real_server()
    expected = "sha256=" + hmac.new(secret.encode(), body, hashlib.sha256).hexdigest()
    return bool(header) and hmac.compare_digest(expected, header.strip())


def _record_receipts(container: Any, payload: dict) -> None:
    """Delivery receipts (sent / delivered / read / failed) for messages ASKODOX sent."""
    try:
        statuses = extract_delivery_statuses(payload)
        if not statuses:
            return
        from app.api.routes.platform import platform

        outbox = platform(container).outbox
        for status in statuses:
            outbox.receipt("whatsapp_cloud", status.provider_message_id, status.status, status.error_message)
    except Exception as error:
        visible_log(f"WHATSAPP RECEIPT ERROR: {type(error).__name__}")


@router.post("/webhook")
async def receive_webhook(request: Request, background_tasks: BackgroundTasks) -> dict:
    """Fast-path media events while preserving the legacy handler for other events."""
    container = request.app.state.container
    raw = await request.body()
    if not await run_in_threadpool(_signature_ok, container, raw, request.headers.get("x-hub-signature-256") or ""):
        visible_log("WHATSAPP WEBHOOK REJECTED: bad or missing X-Hub-Signature-256")
        raise HTTPException(status_code=401, detail="Invalid signature")
    try:
        payload = await request.json()
        await run_in_threadpool(_record_receipts, container, payload)
        audio_messages = extract_audio_messages(payload)
        image_messages = extract_image_messages(payload)
        document_messages = extract_document_messages(payload)
        text_messages = extract_text_messages(payload)
        location_messages = extract_location_messages(payload)
        statuses = extract_delivery_statuses(payload)
    except Exception as error:
        visible_log(f"WHATSAPP FAST PARSER ERROR: {type(error).__name__}: {error}")
        return await legacy_receive_webhook(request)

    from app.api.routes.webhook import auto_reply_on

    # Photos and voice were answered even when answering is switched off; now one switch for all.
    has_fast_media = bool(audio_messages or image_messages or document_messages) and auto_reply_on()
    if not has_fast_media:
        return await legacy_receive_webhook(request)

    accepted_audio, accepted_images, accepted_documents = await run_in_threadpool(
        _accept_media, container, background_tasks, audio_messages, image_messages, document_messages)

    legacy_followup = None
    if text_messages or location_messages or statuses:
        try:
            legacy_followup = await legacy_receive_webhook(request)
        except Exception as error:
            visible_log(f"WHATSAPP FAST LEGACY FOLLOWUP ERROR: {type(error).__name__}: {error}")
            legacy_followup = {"status": "followup_error", "error": str(error)}

    return {
        "status": "accepted",
        "incoming_audio_count": len(audio_messages),
        "background_audio_count": accepted_audio,
        "incoming_image_count": len(image_messages),
        "background_image_count": accepted_images,
        "incoming_document_count": len(document_messages),
        "background_document_count": accepted_documents,
        "legacy_followup_status": legacy_followup.get("status") if isinstance(legacy_followup, dict) else None,
    }


def _accept_media(container: Any, background_tasks: BackgroundTasks, audio_messages: list, image_messages: list,
                  document_messages: list) -> tuple:
    """Kept once each, "got it" sent, the reading itself put behind the answer. Database + messages: in a thread."""
    accepted_audio = 0
    accepted_images = 0
    accepted_documents = 0

    for incoming in audio_messages:
        try:
            if container.inbound_message_repository.exists(incoming.provider_message_id):
                continue
            container.inbound_message_repository.save(
                provider_message_id=incoming.provider_message_id,
                sender_mobile=incoming.sender_mobile,
                message_text=f"AUDIO:{incoming.media_id}",
            )
            _safe_text_send(container, incoming.sender_mobile, VOICE_ACK_TEXT, "voice_ack")
            background_tasks.add_task(_process_audio_background, container, incoming)
            accepted_audio += 1
        except Exception as error:
            visible_log(f"WHATSAPP FAST AUDIO ACCEPT ERROR: {type(error).__name__}: {error}")
            _recover(container, incoming, "audio")

    for incoming in image_messages:
        try:
            if container.inbound_message_repository.exists(incoming.provider_message_id):
                continue
            container.inbound_message_repository.save(
                provider_message_id=incoming.provider_message_id,
                sender_mobile=incoming.sender_mobile,
                message_text=f"IMAGE:{incoming.media_id}",
            )
            _safe_text_send(container, incoming.sender_mobile, IMAGE_ACK_TEXT, "image_ack")
            background_tasks.add_task(_process_image_background, container, incoming)
            accepted_images += 1
        except Exception as error:
            visible_log(f"WHATSAPP FAST IMAGE ACCEPT ERROR: {type(error).__name__}: {error}")
            _recover(container, incoming, "image")

    for incoming in document_messages:
        try:
            if container.inbound_message_repository.exists(incoming.provider_message_id):
                continue
            container.inbound_message_repository.save(
                provider_message_id=incoming.provider_message_id,
                sender_mobile=incoming.sender_mobile,
                message_text=f"DOCUMENT:{incoming.media_id}",
            )
            _safe_text_send(container, incoming.sender_mobile, DOCUMENT_ACK_TEXT, "document_ack")
            background_tasks.add_task(_process_document_background, container, incoming)
            accepted_documents += 1
        except Exception as error:
            visible_log(f"WHATSAPP FAST DOCUMENT ACCEPT ERROR: {type(error).__name__}: {error}")
            _recover(container, incoming, "document")

    return accepted_audio, accepted_images, accepted_documents
