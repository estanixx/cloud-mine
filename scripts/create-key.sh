aws ec2 create-key-pair --key-name minecraft-key --query 'KeyMaterial' --output text > minecraft-key.pem
chmod 400 minecraft-key.pem