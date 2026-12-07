"""Database setup.

Local dev uses SQLite (file ``masih_messenger.db`` next to the server dir).
Production uses PostgreSQL when ``DATABASE_URL`` points at postgres —
the models are plain SQLAlchemy 2.0, so no code change is needed, only
the env var. See ARCHITECTURE.md.
"""
import os

from sqlalchemy import create_engine
from sqlalchemy.orm import declarative_base, sessionmaker

DATABASE_URL = os.environ.get(
    "DATABASE_URL", "sqlite:///./masih_messenger.db"
)

connect_args = {}
if DATABASE_URL.startswith("sqlite"):
    connect_args = {"check_same_thread": False}

engine = create_engine(DATABASE_URL, connect_args=connect_args)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
Base = declarative_base()


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
