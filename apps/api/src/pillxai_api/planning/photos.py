"""Snapshots address an immutable prescription version via the source's id and revision."""

from sqlalchemy import select, tuple_

from ..prescriptions.tables import prescription_versions

VERSION_PHOTO = "@prescription-version"


def snapshot_photos(connection, snapshot, mode):
    """Transform a freshly serialized snapshot for storage, claim, or an HTTP reader."""
    plan = snapshot.get("plan", snapshot)
    sources = plan["sources"]
    keys = [(s["id"], s["revision"]) for s in sources if s["data"].get("image") == VERSION_PHOTO]
    photos = {}
    if keys and mode in ("claim", "inline"):
        table = prescription_versions.c
        rows = connection.execute(select(
            table.prescription_id, table.revision, table.data["image"].astext,
        ).where(tuple_(table.prescription_id, table.revision).in_(keys)))
        photos = {(str(pid), revision): image for pid, revision, image in rows}

    by_id = {}
    for source in sources:
        data = source["data"]
        image = data.get("image")
        if image:
            if mode == "store":
                image = VERSION_PHOTO
            elif mode == "none":
                image = None
            elif image == VERSION_PHOTO:
                image = photos[str(source["id"]), source["revision"]]
        data["image"] = image
        by_id[str(source["id"])] = image
    for tray in plan["trays"]:
        for item in tray["medicines"]:
            rx = item["prescription"]
            rx["data"]["image"] = by_id.get(str(rx["id"])) if mode == "inline" else None
    for batch in snapshot.get("batches", []):
        batch["image"] = by_id.get(str(batch["prescription_id"])) if mode == "inline" else None
    return snapshot
