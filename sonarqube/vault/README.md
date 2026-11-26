# HashiCorp Vault

Example KV v2 setup:

vault secrets enable -path=secret kv-v2

vault kv put secret/assessment/app \
  database_username=appuser \
  database_password=REPLACE_WITH_SECRET

vault policy write assessment-policy policy.hcl

Integrate Kubernetes authentication and Vault Agent Injector
or Secrets Store CSI Driver before using secrets in workloads.

Never commit actual credentials.
