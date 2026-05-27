screen -r mcsrv
ssh -i ~/minecraft-key.pem ec2-user@100.29.177.35
terraform apply -var-file=envs/prod.tfvars