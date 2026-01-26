"""
Test DAG for ClickHouse connection via Vault
"""
from datetime import datetime, timedelta
from airflow import DAG
from airflow.operators.python import PythonOperator
from airflow.hooks.base import BaseHook


def test_clickhouse_connection():
    """Test ClickHouse connection using credentials from Vault"""
    import clickhouse_connect

    # Get connection from Airflow (which gets it from Vault)
    conn = BaseHook.get_connection('clickhouse_default')

    print(f"Connecting to ClickHouse at {conn.host}:{conn.port}")
    print(f"Database: {conn.schema}")
    print(f"User: {conn.login}")

    # Connect to ClickHouse
    client = clickhouse_connect.get_client(
        host=conn.host,
        port=conn.port,
        username=conn.login,
        password=conn.password,
        database=conn.schema or 'default'
    )

    # Test query
    version = client.query("SELECT version()").result_rows[0][0]
    print(f"ClickHouse version: {version}")

    # Query databases
    databases = client.query("SHOW DATABASES").result_rows
    print(f"Available databases: {[db[0] for db in databases]}")

    # Insert test data into analytics.events
    client.command("""
        INSERT INTO analytics.events (event_date, event_type, user_id, event_data)
        VALUES (today(), 'airflow_test', 1, 'Test from Airflow via Vault')
    """)
    print("Inserted test event into analytics.events")

    # Query the inserted data
    result = client.query("""
        SELECT * FROM analytics.events
        WHERE event_type = 'airflow_test'
        ORDER BY event_date DESC
        LIMIT 5
    """)
    print(f"Recent test events: {result.result_rows}")

    return f"Successfully connected to ClickHouse {version}"


default_args = {
    'owner': 'airflow',
    'depends_on_past': False,
    'email_on_failure': False,
    'email_on_retry': False,
    'retries': 1,
    'retry_delay': timedelta(minutes=1),
}

with DAG(
    dag_id='test_clickhouse_vault',
    default_args=default_args,
    description='Test ClickHouse connection via Vault',
    schedule_interval=None,
    start_date=datetime(2024, 1, 1),
    catchup=False,
    tags=['test', 'clickhouse', 'vault'],
) as dag:

    test_connection = PythonOperator(
        task_id='test_clickhouse_connection',
        python_callable=test_clickhouse_connection,
    )
