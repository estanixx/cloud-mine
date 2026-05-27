"""
Lambda Function: Start Minecraft Server EC2 Instance

Esta función se invoca mediante una Function URL pública.
Retorna HTML estilizado para mejor visualización en browser.
Incluye integración con AWS Budgets para mostrar créditos restantes.
"""

import json
import os
import boto3
from datetime import datetime


def get_budget_info(context):
    """Obtiene el gasto actual y límite del presupuesto."""
    try:
        # 1. Obtener AccountId de forma eficiente desde el contexto de la Lambda
        # El ARN es: arn:aws:lambda:region:account-id:function:name
        account_id = context.invoked_function_arn.split(":")[4]
        
        budgets_client = boto3.client('budgets')
        
        response = budgets_client.describe_budget(
            AccountId=account_id,
            BudgetName='minecraft-total-credits-budget'
        )
        
        budget = response['Budget']
        
        # 2. FIX: Acceso correcto a las llaves de Boto3
        actual_spend = budget['CalculatedSpend']['ActualSpend']['Amount']
        budget_limit = budget['BudgetLimit']['Amount']
        
        # Convertir a float y calcular porcentaje
        actual = float(actual_spend)
        limit = float(budget_limit)
        percentage = (actual / limit) * 100
        
        return f"${actual:.2f} / ${limit:.2f} USD ({percentage:.1f}%)"
        
    except Exception as e:
        # Esto te permite ver el error real en CloudWatch Logs
        print(f"Error consultando Budget: {e}")
        return "Cost data pending"

def lambda_handler(event, context):
    """Manejador principal de la función Lambda."""
    
    # Obtener INSTANCE_ID de variables de entorno
    instance_id = os.environ.get('INSTANCE_ID')
    
    # Obtener información del budget
    budget_info = get_budget_info(context)
    
    # Función para generar HTML
    def html_response(status_code, title, message, color="green", details=None):
        # Agregar siempre el budget al details
        all_details = details.copy() if details else {}
        all_details["AWS Credits (Total Year)"] = budget_info
        
        # Generar HTML de la tabla
        details_html = ""
        for k, v in all_details.items():
            details_html += f"<tr><td style='padding: 8px; border-bottom: 1px solid #334155;'><strong>{k}</strong></td><td style='padding: 8px; border-bottom: 1px solid #334155;'>{v}</td></tr>"
        
        status_color = "#22c55e" if status_code == 200 else "#ef4444" if status_code >= 400 else "#f59e0b"
        
        html = f"""
        <!DOCTYPE html>
        <html>
        <head>
            <meta charset="UTF-8">
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <title>Minecraft Server Control</title>
            <style>
                * {{ margin: 0; padding: 0; box-sizing: border-box; }}
                body {{
                    font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
                    background: linear-gradient(135deg, #1e1e2e 0%, #0f0f1a 100%);
                    min-height: 100vh;
                    display: flex;
                    align-items: center;
                    justify-content: center;
                    padding: 20px;
                }}
                .container {{
                    background: #1e1e2e;
                    border-radius: 16px;
                    padding: 40px;
                    max-width: 550px;
                    width: 100%;
                    box-shadow: 0 25px 50px -12px rgba(0, 0, 0, 0.5);
                }}
                h1 {{
                    color: {color};
                    font-size: 28px;
                    margin-bottom: 8px;
                    text-align: center;
                }}
                .subtitle {{
                    color: #94a3b8;
                    text-align: center;
                    margin-bottom: 24px;
                }}
                .status {{
                    background: rgba({color.replace('#', '')}, 0.1);
                    border: 1px solid {color};
                    border-radius: 8px;
                    padding: 16px;
                    text-align: center;
                    margin-bottom: 24px;
                }}
                .status-text {{
                    color: {color};
                    font-size: 18px;
                    font-weight: 600;
                }}
                table {{
                    width: 100%;
                    border-collapse: collapse;
                    margin-top: 16px;
                    background: #0f0f1a;
                    border-radius: 8px;
                    overflow: hidden;
                }}
                th {{
                    background: #334155;
                    color: #f8fafc;
                    padding: 12px;
                    text-align: left;
                    font-weight: 600;
                }}
                td {{
                    color: #e2e8f0;
                }}
                .footer {{
                    text-align: center;
                    margin-top: 24px;
                    color: #64748b;
                    font-size: 12px;
                }}
                .btn {{
                    display: inline-block;
                    background: #22c55e;
                    color: white;
                    padding: 12px 24px;
                    border-radius: 8px;
                    text-decoration: none;
                    font-weight: 600;
                    margin-top: 16px;
                }}
            </style>
        </head>
        <body>
            <div class="container">
                <h1>🎮 Minecraft Server</h1>
                <p class="subtitle">Control Panel</p>
                
                <div class="status">
                    <span class="status-text">{message}</span>
                </div>
                
                <table>
                    <thead>
                        <tr>
                            <th>Metric</th>
                            <th>Value</th>
                        </tr>
                    </thead>
                    <tbody>
                        {details_html}
                    </tbody>
                </table>
                
                <div style="text-align: center;">
                    <a href="?" class="btn">🔄 Refresh</a>
                </div>
                
                <p class="footer">Powered by AWS Lambda • {datetime.utcnow().strftime('%Y-%m-%d %H:%M:%S UTC')}</p>
            </div>
        </body>
        </html>
        """
        return {
            'statusCode': status_code,
            'headers': {
                'Content-Type': 'text/html; charset=utf-8',
                'Cache-Control': 'no-cache'
            },
            'body': html
        }
    
    if not instance_id:
        return html_response(400, "⚠️ Error", "INSTANCE_ID no configurado", "#ef4444")
    
    # Inicializar cliente EC2
    ec2_client = boto3.client('ec2')
    
    try:
        response_desc = ec2_client.describe_instances(InstanceIds=[instance_id])
        instances = response_desc['Reservations'][0]['Instances'] if response_desc['Reservations'] else []
        
        if not instances:
            return html_response(404, "❌ Not Found", f"Instancia {instance_id} no encontrada", "#ef4444")
        
        instance = instances[0]
        current_state = instance['State']['Name']
        
        # Determinar color y mensaje según estado
        if current_state == 'running':
            public_ip = instance.get('PublicIpAddress', 'N/A')
            return html_response(
                200, 
                "✅ Server Running", 
                "El servidor ya está corriendo",
                "#22c55e",
                {
                    "Instance ID": instance_id,
                    "Estado": current_state,
                    "IP Pública": public_ip,
                    "Puerto": "25565"
                }
            )
        
        elif current_state in ['stopped', 'stopping']:
            # Iniciar la instancia
            ec2_client.start_instances(InstanceIds=[instance_id])
            
            return html_response(
                200, 
                "🚀 Starting Server", 
                "Solicitud de inicio enviada",
                "#f59e0b",
                {
                    "Instance ID": instance_id,
                    "Estado Anterior": current_state,
                    "Tiempo estimado": "~3 minutos"
                }
            )
        
        else:
            return html_response(
                409, 
                "⏳ Server Status", 
                f"Estado actual: {current_state}",
                "#f59e0b",
                {
                    "Instance ID": instance_id,
                    "Estado": current_state
                }
            )
    
    except Exception as e:
        return html_response(
            500, 
            "❌ Error", 
            str(e),
            "#ef4444",
            {"Instance ID": instance_id}
        )


# Para pruebas locales
if __name__ == "__main__":
    test_event = {}
    test_context = None
    result = lambda_handler(test_event, test_context)
    print(result['body'][:500] + "...")