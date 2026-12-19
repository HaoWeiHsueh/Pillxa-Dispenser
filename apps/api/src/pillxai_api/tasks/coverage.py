from datetime import date

from sqlalchemy import func, select

from ..planning.tables import previews
from .tables import tasks


def completed_until(connection, resident_id):
    """Only complete real cycles contribute coverage; cancellation revokes it."""
    snapshot = tasks.c.snapshot
    rows = connection.execute(
        select(snapshot["plan"]["dates"][-1].astext,
               snapshot["completed_batches"], snapshot["manual_batches"],
               func.jsonb_array_length(snapshot["batches"])).join(
            previews, previews.c.id == tasks.c.plan_id
        ).where(
            previews.c.snapshot["prior_skip"].as_boolean().is_not(True),
            tasks.c.resident_id == resident_id,
            tasks.c.state.in_(["awaiting_collection", "completed"]),
            snapshot["device"]["configuration"]["mode"].astext == "hardware",
        )
    )
    return max((date.fromisoformat(last) for last, completed, manual, count in rows
                if len(set(completed + (manual or []))) == count), default=None)
