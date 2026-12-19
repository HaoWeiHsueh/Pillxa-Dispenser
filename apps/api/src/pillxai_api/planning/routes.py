from datetime import UTC, datetime
from uuid import UUID as Uuid
from uuid import uuid4
from zoneinfo import ZoneInfo

from fastapi import APIRouter, Request
from sqlalchemy import insert, select

from ..app_settings import AppSettings, read_settings
from ..contracts import ApiError
from ..database import BusinessError, not_found
from ..identity.service import AccountDep, ConnectionDep
from ..prescriptions.service import current_prescriptions
from ..residents.service import resident_row
from ..residents.tables import residents
from ..tasks.app_exit import exit_checkpoints
from ..tasks.coverage import completed_until
from .engine import calculate
from .models import PlanPreview, PlanSnapshot, PreparationItem, PreviewRequest
from .photos import VERSION_PHOTO, snapshot_photos
from .tables import previews

router = APIRouter(
    tags=["planning"], responses={code: {"model": ApiError} for code in (401, 404, 422)}
)


@router.get("/preparation", operation_id="list_preparation", response_model=list[PreparationItem])
def list_preparation(account: AccountDep, connection: ConnectionDep):
    configuration = AppSettings.model_validate(read_settings(connection))
    today = datetime.now(ZoneInfo(configuration.timezone)).date()
    result = []
    checkpoints = exit_checkpoints(connection, today)
    current = select(residents).where(residents.c.deleted_at.is_(None)).order_by(residents.c.name)
    for resident in connection.execute(current).mappings():
        sources = current_prescriptions(connection, resident["id"], image_marker="")
        coverage = completed_until(connection, resident["id"])
        issue = None
        try:
            dates, trays = calculate(
                sources,
                configuration,
                today,
                configuration.preparation_days,
                configuration.split_meals,
                coverage,
            )
            count = sum(len(tray.medicines) for tray in trays)
            if previous := checkpoints.get(resident["id"]):
                dates = previous["plan"]["dates"]
                count = len(previous["batches"]) - sum(len(previous[key]) for key in (
                    "completed_batches", "manual_batches", "skipped_batches"))
        except BusinessError as error:
            if error.code == "no_demand":
                continue
            dates, count, issue = [], len(sources), error.message
        result.append(
            PreparationItem(
                resident_id=resident["id"],
                name=resident["name"],
                bed=resident["bed"],
                early=coverage is not None and (coverage - today).days + 1 > 2,
                medicine_count=count,
                dates=dates,
                coverage_through=coverage,
                issue=issue,
            )
        )
    return result


@router.post(
    "/residents/{resident_id}/plans/preview",
    operation_id="create_plan_preview",
    response_model=PlanPreview,
)
def create_preview(
    resident_id: Uuid,
    data: PreviewRequest,
    account: AccountDep,
    connection: ConnectionDep,
    request: Request,
):
    configuration = AppSettings.model_validate(read_settings(connection, lock=True))
    resident = resident_row(connection, resident_id, lock=True)
    sources = current_prescriptions(connection, resident_id, image_marker=VERSION_PHOTO)
    now = datetime.now(UTC)
    today = now.astimezone(ZoneInfo(configuration.timezone)).date()
    days = data.days if data.days is not None else configuration.preparation_days
    split = data.split_meals if data.split_meals is not None else configuration.split_meals
    coverage = completed_until(connection, resident_id)
    previous = exit_checkpoints(connection, today, resident_id).get(resident_id)
    extra = {}
    message = "预览未执行，不产生已摆药覆盖。"
    if previous:
        original = PlanSnapshot.model_validate(previous["plan"])
        if (original.settings.revision != configuration.revision or
                {(p.id, p.revision) for p in original.sources} !=
                {(p.id, p.revision) for p in sources}):
            raise BusinessError(409, "stale_plan", "退出后用药或设置已变化，请先核对原计划。")
        handled = set(previous["completed_batches"] + previous["manual_batches"]
                      + previous["skipped_batches"])
        index = 0
        trays = []
        for tray in original.trays:
            remaining = [m for i, m in enumerate(tray.medicines, index) if i not in handled]
            index += len(tray.medicines)
            if remaining:
                trays.append(tray.model_copy(update={"medicines": remaining}))
        days, split, dates = original.requested_days, original.split_meals, original.dates
        extra = {"resume_from": previous["id"],
                 "resume_mode": previous["device"]["configuration"]["mode"]}
        prior_skip = connection.execute(select(previews.c.snapshot["prior_skip"].as_boolean())
                                        .where(previews.c.id == previous["plan_id"])).scalar()
        if prior_skip or previous["skipped_batches"]:
            extra["prior_skip"] = True
        message = "同日续摆，请使用原计划药盒，核对并清理待重摆药物已落入的颗粒。"
    else:
        dates, trays = calculate(sources, configuration, today, days, split, coverage)
    snapshot = PlanSnapshot(
        id=uuid4(),
        resident_id=resident_id,
        resident_revision=resident["revision"],
        resident_name=resident["name"],
        bed=resident["bed"],
        business_date=today,
        created_at=now,
        settings=configuration,
        requested_days=days,
        split_meals=split,
        dates=dates,
        slots=["早", "午", "晚"] + (["睡前"] if configuration.bedtime_enabled else []),
        sources=sources,
        trays=trays,
        coverage_through=coverage,
    )
    connection.execute(
        insert(previews).values(
            id=snapshot.id,
            resident_id=resident_id,
            snapshot=snapshot_photos(connection, snapshot.model_dump(mode="json"), "store") | extra,
            created_at=now,
            created_by=account.id,
        )
    )
    mode = "none" if request.headers.get("X-Pillxa-Photos") == "claim" else "inline"
    snapshot = snapshot_photos(connection, snapshot.model_dump(mode="json"), mode)
    return dict(snapshot=snapshot, current=True, message=message)


@router.get("/plans/{plan_id}", operation_id="get_plan_preview", response_model=PlanPreview)
def read_preview(plan_id: Uuid, account: AccountDep, connection: ConnectionDep, request: Request):
    preview = get_preview(plan_id, account, connection)
    mode = "none" if request.headers.get("X-Pillxa-Photos") == "claim" else "inline"
    result = preview.model_dump(mode="json")
    snapshot_photos(connection, result["snapshot"], mode)
    return result


def get_preview(plan_id, account, connection):
    stored = connection.execute(
        select(previews.c.snapshot).where(previews.c.id == plan_id)
    ).scalar()
    if stored is None:
        not_found()
    snapshot = PlanSnapshot.model_validate(stored)
    configuration = AppSettings.model_validate(read_settings(connection, lock=True))
    resident = resident_row(connection, snapshot.resident_id, lock=True)
    sources = current_prescriptions(connection, snapshot.resident_id, image_marker="")

    def versions(rows):
        return {(str(row.id), row.revision) for row in rows}

    checkpoint = exit_checkpoints(connection, snapshot.business_date, snapshot.resident_id).get(
        snapshot.resident_id)
    current = (
        (checkpoint["id"] if checkpoint else None) == stored.get("resume_from")
        and configuration.revision == snapshot.settings.revision
        and resident["revision"] == snapshot.resident_revision
        and versions(sources) == versions(snapshot.sources)
        and datetime.now(ZoneInfo(configuration.timezone)).date() == snapshot.business_date
        and completed_until(connection, snapshot.resident_id) == snapshot.coverage_through
    )
    return PlanPreview(
        snapshot=snapshot,
        current=current,
        message=("同日续摆，请使用原计划药盒，核对并清理待重摆药物已落入的颗粒。"
                 if stored.get("resume_from") else "预览未执行，不产生已摆药覆盖。")
        if current
        else "资料、设置或业务日期已变化，请重新生成计划。",
    )
