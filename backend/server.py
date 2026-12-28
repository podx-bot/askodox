import asyncio

from app.api.app_factory import create_app
from app.api.routes.connected_actions import router as connected_actions_router
from app.api.routes.public_home import router as public_home_router
from app.api.routes.universal_deals import router as universal_deals_router
from app.services.connected_action_service import ConnectedActionService
from app.services.scheduled_task_condition_evaluator import ScheduledTaskConditionEvaluator
from app.services.scheduled_task_delivery_service import ScheduledTaskDeliveryService
from app.services.scheduled_task_worker import ScheduledTaskRunner, ScheduledTaskWorker

app = create_app()
app.include_router(public_home_router)
app.include_router(universal_deals_router)
app.include_router(connected_actions_router)

container = app.state.container
container.connected_action_service = ConnectedActionService(container.settings.database_path)
container.scheduled_task_delivery_service = ScheduledTaskDeliveryService(
    container.settings.database_path
)
container.scheduled_task_condition_evaluator = ScheduledTaskConditionEvaluator(
    container.oasat_live_research_service
)
container.scheduled_task_worker = ScheduledTaskWorker(
    tasks=container.scheduled_task_service,
    deliveries=container.scheduled_task_delivery_service,
    condition_evaluator=container.scheduled_task_condition_evaluator,
)
container.scheduled_task_runner = ScheduledTaskRunner(container.scheduled_task_worker)
# What the server does by itself (order alarms, reminders, tidying up) has its own three threads (periodic_jobs.py).
# With several processes of the server (serve.py) only the first one runs the jobs; the others only write down what
# they counted in their own memory.
from app.services.periodic_jobs import PeriodicJobs, own_memory_jobs  # noqa: E402
from app.services.shared_memory import first_process  # noqa: E402

container.periodic_jobs = PeriodicJobs(container, jobs=None if first_process() else own_memory_jobs())


@app.on_event("startup")
async def start_scheduled_task_runner() -> None:
    if first_process():
        container.scheduled_task_runner.start()
    container.periodic_jobs.start()
    # The new version looks at itself once; until that passed /health says 503 (full audit 2026-12-28).
    from app.services import start_check

    container.start_check_task = start_check.begin(app)


@app.on_event("shutdown")
async def stop_scheduled_task_runner() -> None:
    if getattr(container, "start_check_task", None) is not None:
        container.start_check_task.cancel()
    await container.scheduled_task_runner.stop()
    await container.periodic_jobs.stop()
    try:  # usage counts still in memory are written before the process ends
        await asyncio.to_thread(container.usage_report.flush)
    except Exception:
        pass
    try:  # shop page view counts still in memory too
        from app.services.shop_links import counts_flush

        await asyncio.to_thread(counts_flush)
    except Exception:
        pass
