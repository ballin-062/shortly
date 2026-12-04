"""Runtime configuration, read from environment variables.

Non-sensitive values come from a Kubernetes ConfigMap; the database password
comes from a Kubernetes Secret. Nothing sensitive has a default value.
"""

from __future__ import annotations

import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    app_env: str
    log_level: str
    base_url: str
    code_length: int
    db_host: str
    db_port: int
    db_name: str
    db_user: str
    db_password: str
    db_connect_timeout: int


def load_settings() -> Settings:
    return Settings(
        app_env=os.getenv("APP_ENV", "development"),
        log_level=os.getenv("LOG_LEVEL", "INFO").upper(),
        base_url=os.getenv("BASE_URL", "http://localhost:8080").rstrip("/"),
        code_length=int(os.getenv("CODE_LENGTH", "7")),
        db_host=os.getenv("DB_HOST", "localhost"),
        db_port=int(os.getenv("DB_PORT", "5432")),
        db_name=os.getenv("DB_NAME", "shortly"),
        db_user=os.getenv("DB_USER", "shortly"),
        db_password=os.getenv("DB_PASSWORD", ""),
        db_connect_timeout=int(os.getenv("DB_CONNECT_TIMEOUT", "2")),
    )
