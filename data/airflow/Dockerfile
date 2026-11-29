FROM apache/airflow:3.2.2

# The official image already contains:
#   - apache-airflow-providers-cncf-kubernetes (KubernetesPodOperator)
#   - apache-airflow-providers-standard (PythonOperator)
#   - boto3 for S3 validation
# DAGs and the SparkApplication template are delivered by the git-sync sidecar,
# so this image only pins the base version.
