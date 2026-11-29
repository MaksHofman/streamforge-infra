FROM apache/airflow:3.2.2

USER root

# Apply Debian and Python package fixes that are available independently of the
# Airflow patch release. The Airflow core CVE is tracked in .trivyignore until
# the chart is moved to Airflow 3.3.
RUN apt-get update \
    && apt-get upgrade -y \
    && rm -rf /var/lib/apt/lists/*

RUN python -m pip install --no-cache-dir --root-user-action=ignore --upgrade \
    "Authlib>=1.9.0" \
    "GitPython>=3.1.59" \
    "PyJWT>=2.14.0" \
    "anyio>=4.14.2" \
    "certifi>=2026.10.18" \
    "litellm>=1.84.0" \
    "snowflake-connector-python>=4.7.1" \
    "uv>=0.13.4" \
    "apache-airflow-providers-sftp>=5.8.1"

# The base image ships a nested uv tool environment for prek (a development
# tool). It is not used at runtime and carries an old uv copy; remove it so the
# scan only sees the upgraded uv.
RUN rm -rf /home/airflow/.local/share/uv/tools/prek

# The official image already contains:
#   - apache-airflow-providers-cncf-kubernetes (KubernetesPodOperator)
#   - apache-airflow-providers-standard (PythonOperator)
#   - boto3 for S3 validation
# DAGs and the SparkApplication template are delivered by the git-sync sidecar.
USER 50000
