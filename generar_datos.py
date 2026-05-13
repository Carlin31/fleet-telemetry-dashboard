import pandas as pd
import numpy as np
from datetime import datetime, timedelta
import random

def generar_datos_telemetria(num_registros=5000):
    # IDs de 5 tractocamiones ficticios
    vehiculos = ['TRK-001', 'TRK-002', 'TRK-003', 'TRK-004', 'TRK-005']
    
    # Coordenadas base simuladas (Ruta Veracruz - Puebla pasando por Altas Montañas)
    # Rango aproximado: Lat 18.8 a 19.2, Lon -97.3 a -96.1
    
    datos = []
    tiempo_actual = datetime.now() - timedelta(days=7) # Datos de la última semana

    for _ in range(num_registros):
        vehiculo = random.choice(vehiculos)
        tiempo_actual += timedelta(minutes=random.randint(1, 15)) # Pings cada 1-15 min
        
        # Simular comportamiento
        estado_conduccion = random.choices(['carretera', 'trafico', 'parado'], weights=[0.6, 0.3, 0.1])[0]
        
        if estado_conduccion == 'carretera':
            velocidad = random.randint(70, 110)
            rpm = random.randint(1500, 2500)
            temp = random.uniform(85.0, 95.0)
        elif estado_conduccion == 'trafico':
            velocidad = random.randint(10, 40)
            rpm = random.randint(1000, 1800)
            temp = random.uniform(90.0, 102.0)
        else: # Parado (Ralentí)
            velocidad = 0
            rpm = random.randint(600, 800)
            temp = random.uniform(80.0, 85.0)
            
        # Generar eventos anómalos basados en la lógica
        evento = "Normal"
        if velocidad > 95:
            evento = "Exceso de Velocidad"
        elif velocidad == 0 and random.random() < 0.2:
            evento = "Ralentí Prolongado"
        elif velocidad > 50 and random.random() < 0.05:
            evento = "Frenado Brusco"
            temp += 5 # El frenado brusco puede subir un poco la temperatura

        # Coordenadas geográficas aleatorias en la ruta
        lat = round(random.uniform(18.8000, 19.2000), 6)
        lon = round(random.uniform(-97.3000, -96.1000), 6)

        datos.append([
            vehiculo, 
            tiempo_actual.strftime('%Y-%m-%d %H:%M:%S'), 
            lat, lon, velocidad, rpm, round(temp, 1), evento
        ])

    # Crear DataFrame y guardar
    df = pd.DataFrame(datos, columns=[
        'id_vehiculo', 'timestamp', 'latitud', 'longitud', 
        'velocidad_kmh', 'rpm', 'temperatura_c', 'evento'
    ])
    
    df.to_csv('telemetria_flotilla.csv', index=False)
    print(f"Archivo 'telemetria_flotilla.csv' generado con {num_registros} registros.")

# Ejecutar la función
if __name__ == "__main__":
    generar_datos_telemetria()