from uuid import UUID

from fastapi import APIRouter, Query, Request
from sqlalchemy import select

from ..contracts import ApiError
from ..database import not_found
from ..identity.service import AccountDep, ConnectionDep
from ..planning.photos import VERSION_PHOTO
from ..residents.service import resident_row
from .models import PrescriptionPhoto, PrescriptionView, SavePrescription
from .service import current_prescriptions, prescription_row, remove, save
from .tables import prescription_versions, prescriptions

router = APIRouter(
    prefix="/residents/{resident_id}/prescriptions",
    tags=["prescriptions"],
    responses={code: {"model": ApiError} for code in (401, 403, 404, 409, 422)},
)


@router.get("", operation_id="list_prescriptions", response_model=list[PrescriptionView])
def list_prescriptions(
    resident_id: UUID, account: AccountDep, connection: ConnectionDep, request: Request
):
    resident_row(connection, resident_id)
    marker = VERSION_PHOTO if request.headers.get("X-Pillxa-Photos") == "claim" else None
    return current_prescriptions(connection, resident_id, image_marker=marker)


@router.get(
    "/{prescription_id}/versions/{revision}/photo",
    operation_id="get_prescription_photo",
    response_model=PrescriptionPhoto,
)
def photo(
    resident_id: UUID,
    prescription_id: UUID,
    revision: int,
    account: AccountDep,
    connection: ConnectionDep,
):
    versions = prescription_versions.c
    row = connection.execute(
        select(versions.data["image"].astext)
        .select_from(prescription_versions.join(prescriptions))
        .where(
            prescriptions.c.resident_id == resident_id,
            versions.prescription_id == prescription_id,
            versions.revision == revision,
        )
    ).first()
    if row is None:
        not_found()
    return {"image": row[0]}


@router.delete("/{prescription_id}", operation_id="delete_prescription", status_code=204)
def delete(
    resident_id: UUID,
    prescription_id: UUID,
    account: AccountDep,
    connection: ConnectionDep,
    expected_revision: int = Query(ge=1),
):
    remove(connection, account, resident_id, prescription_id, expected_revision)


@router.put("/{prescription_id}", operation_id="save_prescription", response_model=PrescriptionView)
def put(
    resident_id: UUID,
    prescription_id: UUID,
    data: SavePrescription,
    account: AccountDep,
    connection: ConnectionDep,
    request: Request,
):
    saved = save(connection, account, resident_id, prescription_id, data)
    if request.headers.get("X-Pillxa-Photos") == "claim" and data.data.image is None:
        return dict(saved) | {
            "data": saved["data"] | {"image": VERSION_PHOTO if saved["data"].get("image") else None}
        }
    return saved


@router.get(
    "/{prescription_id}/versions",
    operation_id="list_prescription_versions",
    response_model=list[PrescriptionView],
)
def versions(
    resident_id: UUID, prescription_id: UUID, account: AccountDep, connection: ConnectionDep
):
    prescription_row(connection, resident_id, prescription_id, include_deleted=True)
    rows = connection.execute(
        select(prescription_versions)
        .where(
            prescription_versions.c.prescription_id == prescription_id,
        )
        .order_by(prescription_versions.c.revision.desc())
    ).mappings()
    return [
        dict(
            id=prescription_id,
            resident_id=resident_id,
            medicine_id=row["medicine_id"],
            revision=row["revision"],
            data=row["data"],
            updated_at=row["at"],
            updated_by=row["actor_id"],
        )
        for row in rows
    ]
