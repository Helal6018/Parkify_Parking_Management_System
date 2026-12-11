"""Tiny database helper shared by all modules (psycopg 3)."""
import os

# psycopg's bundled DLL can be blocked by Windows Smart App Control.
# Fall back to the libpq.dll that ships with PostgreSQL itself.
_PG_BIN = os.getenv("PG_BIN", r"C:\Program Files\PostgreSQL\18\bin")
if os.name == "nt" and os.path.isdir(_PG_BIN):
    os.environ["PATH"] = _PG_BIN + os.pathsep + os.environ.get("PATH", "")
    os.environ.setdefault("PSYCOPG_IMPL", "python")

import psycopg  # noqa: E402
from psycopg.rows import dict_row
from flask import g


def get_conn():
    if "db" not in g:
        g.db = psycopg.connect(
            host=os.getenv("PGHOST", "localhost"),
            port=os.getenv("PGPORT", "5432"),
            dbname=os.getenv("PGDATABASE", "parkify"),
            user=os.getenv("PGUSER", "postgres"),
            password=os.getenv("PGPASSWORD", ""),
            row_factory=dict_row,
        )
    return g.db


def close_conn(_exc=None):
    db = g.pop("db", None)
    if db is not None:
        db.close()


def query(sql, params=None, one=False):
    """Run a SELECT and return rows (or one row)."""
    with get_conn().cursor() as cur:
        cur.execute(sql, params or ())
        rows = cur.fetchall()
    get_conn().commit()
    return (rows[0] if rows else None) if one else rows


def execute(sql, params=None, fetch_one=False):
    """Run INSERT/UPDATE/DELETE/CALL inside a transaction.

    Returns the first row if fetch_one=True. Raises DbError with a clean
    message when PostgreSQL rejects the change (constraint, trigger...).
    """
    conn = get_conn()
    try:
        with conn.cursor() as cur:
            cur.execute(sql, params or ())
            row = cur.fetchone() if fetch_one else None
        conn.commit()
        return row
    except psycopg.Error as e:
        conn.rollback()
        msg = e.diag.message_primary if e.diag and e.diag.message_primary else str(e)
        raise DbError(msg) from e


class DbError(Exception):
    pass
