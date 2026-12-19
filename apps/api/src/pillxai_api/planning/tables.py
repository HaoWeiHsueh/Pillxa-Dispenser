from sqlalchemy import Column, DateTime, ForeignKey, Table
from sqlalchemy.dialects.postgresql import JSONB, UUID

from ..database import metadata

previews = Table(
    "plan_previews",
    metadata,
    Column("id", UUID(as_uuid=True), primary_key=True),
    Column("resident_id", UUID(as_uuid=True), ForeignKey("residents.id"), nullable=False),
    Column("snapshot", JSONB, nullable=False),
    Column("created_at", DateTime(timezone=True), nullable=False),
    Column("created_by", UUID(as_uuid=True), ForeignKey("accounts.id"), nullable=False),
)
