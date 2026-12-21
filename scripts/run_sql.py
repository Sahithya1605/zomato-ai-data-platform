"""Run a .sql file against Snowflake using the same env vars as dbt (password or key-pair).

Usage:  python scripts/run_sql.py snowflake/05_copy_into.sql
The file's own USE ROLE statements apply (05_copy_into.sql uses ACCOUNTADMIN).
"""
import io
import os
import sys

import snowflake.connector
from dotenv import load_dotenv
from snowflake.connector.util_text import split_statements

load_dotenv()


def connect():
    params = dict(
        account=os.environ["SNOWFLAKE_ACCOUNT"],
        user=os.environ["SNOWFLAKE_USER"],
        role=os.getenv("SNOWFLAKE_ROLE", "DBT_ROLE"),
        warehouse=os.getenv("SNOWFLAKE_WAREHOUSE", "ZOMATO_WH"),
    )
    key_path = os.getenv("SNOWFLAKE_PRIVATE_KEY_PATH")
    if key_path:
        params.update(authenticator="SNOWFLAKE_JWT", private_key_file=os.path.expanduser(key_path))
    else:
        params["password"] = os.environ["SNOWFLAKE_PASSWORD"]
    return snowflake.connector.connect(**params)


def main(path):
    with open(path) as f, connect() as conn:
        for stmt, _ in split_statements(io.StringIO(f.read()), remove_comments=True):
            cur = conn.cursor().execute(stmt)
            print(f"\n>>> {stmt.strip().splitlines()[0][:100]}")
            if cur.description:
                print(" | ".join(d[0] for d in cur.description))
                for row in cur.fetchmany(50):
                    print(" | ".join("" if v is None else str(v) for v in row))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
