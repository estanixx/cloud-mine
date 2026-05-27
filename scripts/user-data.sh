#!/bin/bash
set -e

# =====================================================
# 1. Actualizar paquetes e instalar dependencias
# =====================================================
sudo dnf update -y
# Aseguramos aws-cli por si la AMI no lo trae y quitamos curl para evitar conflictos
sudo dnf install -y java-17-amazon-corretto screen aws-cli

# =====================================================
# 2. CREACIÓN DE SWAP (CRÍTICO PARA 200 MODS)
# =====================================================
if ! swapon --show | grep -q "/swapfile"; then
    echo "Creando swap de 2GB..."
    sudo dd if=/dev/zero of=/swapfile bs=128M count=16
    sudo chmod 600 /swapfile
    sudo mkswap /swapfile
    sudo swapon /swapfile
    echo '/swapfile swap swap defaults 0 0' | sudo tee -a /etc/fstab
fi

# =====================================================
# 3. Montar volumen EBS para datos de Minecraft
# =====================================================
sudo mkdir -p /minecraft
DEVICE=""
for i in {1..30}; do
    if [ -b "/dev/nvme1n1" ]; then
        DEVICE="/dev/nvme1n1"
        break
    fi
    sleep 1
done

if [ -n "$DEVICE" ]; then
    if ! mountpoint -q /minecraft; then
        if ! file -s $DEVICE | grep -q "filesystem"; then
            sudo mkfs.xfs $DEVICE
        fi
        sudo mount $DEVICE /minecraft
        echo "$DEVICE /minecraft xfs defaults,nofail 0 2" | sudo tee -a /etc/fstab
    fi
fi
sudo chown -R ec2-user:ec2-user /minecraft

# =====================================================
# 4. Sync condicional desde S3
# =====================================================
S3_BUCKET="minecraft-data-estanix-871696174477"
cd /minecraft

# Sincronización inteligente
if [ ! -d "/minecraft/world" ] || [ ! -d "/minecraft/mods" ]; then
    aws s3 cp s3://$${S3_BUCKET}/ /minecraft/ --recursive --exclude "*:Zone.Identifier"
    aws s3 cp s3://$${S3_BUCKET}/server-icon.png /minecraft/server-icon.png 2>/dev/null || true
fi

# =====================================================
# 5. Ejecutar installer de Forge y Configurar RAM
# =====================================================
FORGE_INSTALLER=$(ls /minecraft/*-installer*.jar 2>/dev/null | head -1)
if [ -n "$FORGE_INSTALLER" ]; then
    java -jar "$FORGE_INSTALLER" --installServer
    rm -f "$FORGE_INSTALLER"
fi

# Ajustar memoria JVM (5.5G es más seguro que 6G para evitar el OOM Killer)
if [ -f /minecraft/user_jvm_args.txt ]; then
    sed -i '/-Xm[x s]/d' /minecraft/user_jvm_args.txt
    printf "%s\n%s\n" "-Xms2G" "-Xmx5500M" >> /minecraft/user_jvm_args.txt
fi

echo "eula=true" > /minecraft/eula.txt
sudo chown -R ec2-user:ec2-user /minecraft

# =====================================================
# 6. Script de inicio CORREGIDO
# =====================================================
cat > /minecraft/start.sh <<'START_SCRIPT'
#!/bin/bash
cd /minecraft

# LIMPIEZA: Borrar el log viejo para que el script de métricas no se confunda
[ -f logs/latest.log ] && rm logs/latest.log

# 1. Forzar colores en la terminal
export TERM=xterm-256color

# 2. MOTD Loading
if [ -f server.properties ]; then
    sed -i 's/motd=.*/motd=§6Server is Loading... Please wait./' server.properties
fi

# 3. Bucle de monitoreo de MOTD (en background antes de iniciar el server)
(
    for i in {1..150}; do
        if grep -q "Done" /minecraft/logs/latest.log 2>/dev/null; then
            sed -i 's/motd=.*/motd=§aServer is UP! Enjoy your game./' server.properties
            break
        fi
        sleep 5
    done
) &

# 1. Borrar carpetas de caché de Sinytra/Connector que suelen corromperse
echo "Limpiando caché de compatibilidad..."
rm -rf .connector/
rm -rf config/connector/

# 2. Borrar logs viejos y archivos temporales de Mixin
rm -f logs/latest.log
rm -rf .mixin.out/

# 4. INICIAR SERVIDOR (SIN &)
# Al ejecutarlo sin el &, screen se conecta directamente a la entrada/salida de Java
if [ -f "./run.sh" ]; then
    chmod +x ./run.sh
    # Quitamos el nogui si quieres intentar forzar consola interactiva, 
    # pero el run.sh de Forge ya lo maneja.
    ./run.sh
else
    echo "No se encontró run.sh"
    exit 1
fi
START_SCRIPT

chmod +x /minecraft/start.sh
sudo chown ec2-user:ec2-user /minecraft/start.sh

# =====================================================
# 7. Crear e instalar servicio Systemd
# =====================================================
cat > /tmp/minecraft.service <<'SYSTEMD_SERVICE'
[Unit]
Description=Minecraft Server Forge
After=network-online.target
Wants=network-online.target

[Service]
# 'forking' es correcto para screen -dmS
Type=forking
User=ec2-user
WorkingDirectory=/minecraft

# El flag -L crea un log físico. Aseguramos que el archivo exista y tenga permisos.
ExecStartPre=/usr/bin/touch /minecraft/screen.log
ExecStartPre=/usr/bin/chmod 644 /minecraft/screen.log

# Iniciamos el screen
ExecStart=/usr/bin/screen -L -Logfile /minecraft/screen.log -dmS mcsrv /minecraft/start.sh

# SHUTDOWN GRACIOSO: 
# 1. Avisamos y guardamos (opcional pero recomendado)
# 2. Enviamos el stop. 
# Usamos /bin/bash -c para poder encadenar comandos si quisieras.
ExecStop=/usr/bin/screen -S mcsrv -X stuff "say §c¡SERVIDOR APAGÁNDOSE EN 10 SEGUNDOS!§r\n"
ExecStop=/usr/bin/sleep 10
ExecStop=/usr/bin/screen -S mcsrv -X stuff "save-all\n"
ExecStop=/usr/bin/screen -S mcsrv -X stuff "stop\n"

# Esperamos a que el proceso de Java cierre limpio antes de que Systemd mate el screen
# Para 200 mods, 60s está bien, pero si el mundo es muy grande, podrías subirlo a 120s.
TimeoutStopSec=180

Restart=on-failure
RestartSec=10

# Esto evita que Systemd mate el proceso si cree que "tardó mucho" en arrancar
# (Muy útil con Forge y muchos mods)
TimeoutStartSec=0

[Install]
WantedBy=multi-user.target
SYSTEMD_SERVICE

sudo cp /tmp/minecraft.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable minecraft.service

# =====================================================
# 8. Script de métricas CloudWatch (FIXED: User Context)
# =====================================================
cat > /usr/local/bin/minecraft-metrics.sh <<'METRICS_SCRIPT'
#!/bin/bash
METRIC_NAMESPACE="Minecraft/Server"
LOG_FILE="/minecraft/logs/latest.log"

# 1. Metadata IMDSv2
TOKEN=$(curl -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 21600" 2>/dev/null)
INSTANCE_ID=$(curl -H "X-aws-ec2-metadata-token: $TOKEN" -s http://169.254.169.254/latest/meta-data/instance-id)
REGION=$(curl -H "X-aws-ec2-metadata-token: $TOKEN" -s http://169.254.169.254/latest/meta-data/placement/region)

# 2. Guardia de arranque
while [ ! -f "$LOG_FILE" ] || ! grep -q "HELLO from server starting" "$LOG_FILE"; do
    sleep 10
done
echo "$(date): Servidor detectado. Reseteando alarma a OK..." >> /home/ec2-user/minecraft-metrics.log
aws cloudwatch set-alarm-state \
    --alarm-name "${project_name}-no-players-stop" \
    --state-value OK \
    --state-reason "Server restarted, resetting monitoring" \
    --region "$REGION"
if [ $? -ne 0 ]; then
    echo "$(date): ERROR al resetear la alarma. Revisa los permisos IAM." >> /home/ec2-user/minecraft-metrics.log
fi
get_player_count() {
    # FIX: Ejecutar como ec2-user y enviar errores a /dev/null
    sudo -u ec2-user /usr/bin/screen -S mcsrv -X stuff "list\n" > /dev/null 2>&1
    sleep 5
    
    # Extraer solo el número
    local count=$(tail -n 150 "$LOG_FILE" | grep "players online" | tail -n 1 | grep -oE "There are [0-9]+" | awk '{print $3}' | tr -dc '0-9')
    
    # Si está vacío o no es número, forzar 0
    if [[ ! "$count" =~ ^[0-9]+$ ]]; then
        echo "0"
    else
        echo "$count"
    fi
}

while true; do
    # Capturamos SOLO lo que el echo de la función devuelve
    PLAYER_COUNT=$(get_player_count)
    
    # Envío a CloudWatch
    aws cloudwatch put-metric-data \
        --namespace "$METRIC_NAMESPACE" \
        --metric-name "PlayerCount" \
        --value "$PLAYER_COUNT" \
        --dimensions InstanceId=$INSTANCE_ID \
        --region "$REGION"
    
    sleep 60
done
METRICS_SCRIPT

sudo chmod +x /usr/local/bin/minecraft-metrics.sh


# =====================================================
# 9. CREAR SERVICIO SYSTEMD PARA MÉTRICAS
# =====================================================
cat > /etc/systemd/system/minecraft-metrics.service <<'METRICS_SERVICE'
[Unit]
Description=Minecraft Player Count Metrics
After=minecraft.service
Wants=minecraft.service

[Service]
Type=simple
User=root
WorkingDirectory=/minecraft
ExecStart=/usr/bin/bash /usr/local/bin/minecraft-metrics.sh
Restart=on-failure
RestartSec=30

[Install]
WantedBy=multi-user.target
METRICS_SERVICE

# =====================================================
# 9. Iniciar el servidor via Systemd
# =====================================================
sudo systemctl daemon-reload
sudo systemctl enable minecraft.service
sudo systemctl enable minecraft-metrics.service

sudo systemctl start minecraft.service
sudo systemctl start minecraft-metrics.service
echo "Servidor Minecraft iniciado automáticamente via Systemd"