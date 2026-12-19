"""Evidence for a controlled exit and its same-day continuation."""

from sqlalchemy import exists, select

from .tables import events, tasks


def exit_checkpoints(connection, today, resident_id=None):
    settled = exists().where(events.c.task_id == tasks.c.id,
                             events.c.data["kind"].astext == "app_exit_settled")
    query = select(tasks.c.resident_id, tasks.c.snapshot, tasks.c.state).where(
        tasks.c.snapshot["plan"]["business_date"].astext == today.isoformat(),
        (tasks.c.state == "completed") | settled,
    ).distinct(tasks.c.resident_id).order_by(
        tasks.c.resident_id, tasks.c.snapshot["plan"]["created_at"].astext.desc())
    if resident_id is not None:
        query = query.where(tasks.c.resident_id == resident_id)
    latest = query.subquery()
    partial = select(latest.c.resident_id, latest.c.snapshot).where(latest.c.state == "cancelled")
    return {row.resident_id: row.snapshot for row in connection.execute(partial)}


def confirmed_exit(records, task, batch, manual):
    config = task.device.configuration
    expected = [(kind, command) for command in ("stop_app", "exit", "open", "close")
                for kind in ("written", "ack", "command_done")]
    opening_done = expected.index(("command_done", "open"))
    awaiting_close = expected.index(("written", "close"))
    stage = -1
    present = {}
    valid = {("rfid", uid) for uid in task.labels}
    valid.update((b.source, b.value) for b in task.recognition_bindings
                 if b.resident_id == task.plan.resident_id)
    removed = ready = matched_departure = False
    opened_before_batch = False
    issued_matrix = False
    for record in records:
        if record["batch"] != batch:
            continue
        kind, data = record["kind"], record["detail"]
        if kind == "command_done" and data.get("command") == "open":
            opened_before_batch = True
        if kind == "batch_started" or kind == "written" and data.get("command") == "matrix":
            issued_matrix = True
        if issued_matrix or kind in ("recovered", "recovery"):
            opened_before_batch = False
        if (kind == "app_exit_between" and not manual and opened_before_batch and batch > 0
                and task.batches[batch].tray != task.batches[batch - 1].tray):
            stage = awaiting_close
            present = {k: v for k, v in (("rfid", data.get("uid")),
                                          ("barcode", data.get("barcode"))) if v}
            removed = data.get("empty") is True and not present
            continue
        if kind == "app_exit_requested":
            stage = 0 if data.get("manual") is manual else -1
            present.clear()
            removed = ready = matched_departure = False
        elif kind in ("recovery", "recovered", "batch_finished", "cancel_intent"):
            stage = -1
        elif stage >= 0:
            if kind == "collection_box" and stage == opening_done:
                present = {k: v for k, v in (("rfid", data.get("uid")),
                                              ("barcode", data.get("barcode"))) if v}
            elif kind == "feedback" and stage >= awaiting_close:
                feedback = data.get("kind")
                raw = data.get("raw")
                if feedback in ("rfid", "barcodeAppeared") or raw == config.tray_present_line:
                    if stage > awaiting_close:
                        return False
                    removed = matched_departure = False
                    if feedback == "rfid":
                        present["rfid"] = data.get("uid")
                    if feedback == "barcodeAppeared":
                        present["barcode"] = data.get("barcode")
                elif config.barcode_removal_closes:
                    if not task.identifier_collection:
                        codes = [value for source, value in valid if source == "barcode"]
                        if len(codes) == 1 and raw == f"DISAPPEARED,{codes[0]}":
                            removed = True
                        continue
                    source = "rfid" if feedback == "noCard" else "barcode"
                    departed = (feedback == "noCard" and raw == "NO CARD" or
                                feedback == "barcodeDisappeared" and
                                data.get("barcode") == present.get("barcode") and
                                raw == f"DISAPPEARED,{present.get('barcode')}")
                    if departed and source in present:
                        matched_departure |= (source, present.pop(source)) in valid
                        removed = matched_departure and not present
                elif config.feedback_verified and data.get("raw") == config.tray_absent_line:
                    removed = True
                elif stage > awaiting_close and raw == config.ready_line:
                    ready = True
            elif kind in ("written", "ack", "command_done"):
                pair = kind, data.get("command")
                if stage < len(expected) and pair == expected[stage]:
                    if stage == awaiting_close and not removed:
                        return False
                    stage += 1
                elif stage or pair[1] in ("stop_app", "exit", "open", "close"):
                    return False
    return stage == len(expected) and removed and (config.barcode_removal_closes or ready)
