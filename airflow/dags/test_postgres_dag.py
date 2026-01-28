"""
Test DAG for PostgreSQL connection via Vault
"""
from datetime import datetime, timedelta
from airflow import DAG
from airflow.operators.python import PythonOperator
from airflow.hooks.base import BaseHook


def test_postgres_connection():
    """Test PostgreSQL connection using credentials from Vault"""
    import psycopg2

    # Get connection from Airflow (which gets it from Vault)
    conn = BaseHook.get_connection('ggg')

    print(f"Connecting to PostgreSQL at {conn.host}:{conn.port}")
    print(f"Database: {conn.schema}")
    print(f"User: {conn.login}")
    print(f"Password: {conn.password}")

    # Connect to PostgreSQL
    # pg_conn = psycopg2.connect(
    #     host=conn.host,
    #     port=conn.port,
    #     database=conn.schema,
    #     user=conn.login,
    #     password=conn.password
    # )

    # cursor = pg_conn.cursor()

    # Test query
    # cursor.execute("SELECT version();")
    # version = cursor.fetchone()
    # print(f"PostgreSQL version: {version[0]}")

    # # Create test table
    # cursor.execute("""
    #     CREATE TABLE IF NOT EXISTS vault_test (
    #         id SERIAL PRIMARY KEY,
    #         message TEXT,
    #         created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    #     );
    # """)

    # Insert test data
    # cursor.execute(
    #     "INSERT INTO vault_test (message) VALUES (%s) RETURNING id;",
    #     (f"Test from Airflow at {datetime.now()}",)
    # )
    # inserted_id = cursor.fetchone()[0]
    # print(f"Inserted row with id: {inserted_id}")

    # pg_conn.commit()
    # cursor.close()
    # pg_conn.close()

    # return f"Successfully connected and inserted row {inserted_id}"
    return "PostgreSQL connection test logic executed (connection code commented out)."


default_args = {
    'owner': 'airflow',
    'depends_on_past': False,
    'email_on_failure': False,
    'email_on_retry': False,
    'retries': 1,
    'retry_delay': timedelta(minutes=1),
}

with DAG(
    dag_id='test_postgres_vault',
    default_args=default_args,
    description='Test PostgreSQL connection via Vault',
    schedule_interval=None,
    start_date=datetime(2024, 1, 1),
    catchup=False,
    tags=['test', 'postgres', 'vault'],
) as dag:

    test_connection = PythonOperator(
        task_id='test_postgres_connection',
        python_callable=test_postgres_connection,
    )
