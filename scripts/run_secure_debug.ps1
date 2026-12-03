param(
    [Parameter(Mandatory = $true)]
    [string]$DeviceId
)

$ErrorActionPreference = 'Stop'

$secretsRoot = 'C:\Users\Supreme Traders\Documents\all_projects_secrets_backup\myexpence'
$supabaseFile = Join-Path $secretsRoot 'supabase_secrets.json'
$googleFile = Join-Path $secretsRoot 'android\app\google-services.json'
$flutter = 'C:\flutter_sdk\bin\flutter.bat'

$supabase = Get-Content -Raw $supabaseFile | ConvertFrom-Json
$google = Get-Content -Raw $googleFile | ConvertFrom-Json
$oauthClients = @(
    $google.client.oauth_client
    $google.client.services.appinvite_service.other_platform_oauth_client
)
$webClient = $oauthClients |
    Where-Object { $_.client_type -eq 3 } |
    Select-Object -First 1

if (-not $supabase.SUPABASE_URL -or
    -not $supabase.SUPABASE_ANON_KEY -or
    -not $webClient.client_id) {
    throw 'Required Supabase or Google build configuration is missing.'
}

& $flutter run -d $DeviceId --debug `
    "--dart-define=SUPABASE_URL=$($supabase.SUPABASE_URL)" `
    "--dart-define=SUPABASE_PUBLISHABLE_KEY=$($supabase.SUPABASE_ANON_KEY)" `
    "--dart-define=GOOGLE_WEB_CLIENT_ID=$($webClient.client_id)"

