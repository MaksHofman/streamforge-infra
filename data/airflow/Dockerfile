FROM apache/airflow:3.2.2

USER airflow

COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir \
    --constraint "https://raw.githubusercontent.com/apache/airflow/constraints-3.2.2/constraints-3.12.txt" \
    -r /tmp/requirements.txt

# DAGs and SparkApplication templates are delivered by the Airflow git-sync
# sidecar, so they are intentionally not baked into the image.
