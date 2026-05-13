import pandas as pd
from sqlalchemy import create_engine
import os
from dotenv import load_dotenv

# 1. Cargar las variables del archivo .env
load_dotenv()

def cargar_datos_a_sql():
    print("Leyendo archivo CSV...")
    # Asegúrate de que el nombre coincida con el CSV que generaste
    df = pd.read_csv('telemetria_flotilla.csv')

    # 2. Obtener credenciales de las variables de entorno
    user = os.getenv('DB_USER')
    password = os.getenv('DB_PASSWORD')
    host = os.getenv('DB_HOST')
    port = os.getenv('DB_PORT')
    dbname = os.getenv('DB_NAME')

    # 3. Crear la cadena de conexión para PostgreSQL
    cadena_conexion = f'postgresql://{user}:{password}@{host}:{port}/{dbname}'
    engine = create_engine(cadena_conexion)

    print("Conectando y cargando datos a PostgreSQL...")
    
    # 4. Insertar los datos en la tabla
    # if_exists='append' respeta la estructura de la tabla que ya creaste en pgAdmin
    # index=False evita subir la columna de índice de pandas
    try:
        df.to_sql('logs_telemetria', con=engine, if_exists='append', index=False)
        print("¡Carga completada exitosamente! Ve a pgAdmin y revisa la tabla.")
    except Exception as e:
        print(f"Ocurrió un error: {e}")

if __name__ == "__main__":
    cargar_datos_a_sql()