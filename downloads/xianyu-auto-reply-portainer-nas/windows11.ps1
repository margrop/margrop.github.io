$ErrorActionPreference = "Stop"
py -3 (Join-Path $PSScriptRoot "deploy.py") @args
exit $LASTEXITCODE
