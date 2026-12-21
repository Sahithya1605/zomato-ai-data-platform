# Airflow 3.x image + Snowflake provider + FAB auth (for admin/admin login) + dbt venv + anthropic.
# Bump the tag to the newest 3.x if you like (e.g. 3.0.4 / 3.1.x).
FROM apache/airflow:3.0.3

# Providers: snowflake (COPY task), fab (classic username/password login); anthropic for the Claude task.
# Pin apache-airflow to the base image version (Airflow docs recommendation) so pip can never
# up/downgrade Airflow. The snowflake + fab providers already ship in the base image.
RUN pip install --no-cache-dir \
      "apache-airflow==${AIRFLOW_VERSION}" \
      apache-airflow-providers-snowflake \
      apache-airflow-providers-fab \
      anthropic \
      python-dotenv

# dbt in its own venv so it never clashes with Airflow's deps. DAG calls /opt/airflow/dbt_venv/bin/dbt
# dbt 1.11: needs >=1.10 for the `arguments:` test syntax in _marts.yml; 1.12 adds
# dbt-core-experimental-parser, which has no Linux wheel and hangs building from source.
RUN python -m venv /opt/airflow/dbt_venv && \
    /opt/airflow/dbt_venv/bin/pip install --no-cache-dir "dbt-core~=1.11.0" "dbt-snowflake~=1.11.0"
