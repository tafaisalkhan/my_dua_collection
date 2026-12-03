param(
    [Parameter(Mandatory = $true)]
    [string]$DeviceId
)

$ErrorActionPreference = 'Stop'

$secretsRoot = 'C:\Users\Supreme Traders\Documents\all_projects_secrets_backup\myexpence'
$supabaseFile = Join-Path $secretsRoot 'supabase_secrets.json'
$googleFile = Join-Path $secretsRoot 'android\app\google-services.json'
$admobFile = Join-Path $PSScriptRoot '..\admob_secrets.json'
$flutterRoot = 'C:\flutter_sdk'
$dart = Join-Path $flutterRoot 'bin\cache\dart-sdk\bin\dart.exe'
$flutterPackages = Join-Path $flutterRoot 'packages\flutter_tools\.dart_tool\package_config.json'
$flutterSnapshot = Join-Path $flutterRoot 'bin\cache\flutter_tools.snapshot'

$supabase = Get-Content -Raw $supabaseFile | ConvertFrom-Json
$google = Get-Content -Raw $googleFile | ConvertFrom-Json
$admob = Get-Content -Raw $admobFile | ConvertFrom-Json
$oauthClients = @(
    $google.client.oauth_client
    $google.client.services.appinvite_service.other_platform_oauth_client
)
$webClient = $oauthClients |
    Where-Object { $_.client_type -eq 3 } |
    Select-Object -First 1

if (-not $supabase.SUPABASE_URL -or
    -not $supabase.SUPABASE_ANON_KEY -or
    -not $webClient.client_id -or
    -not $admob.ADMOB_APP_ID -or
    -not $admob.ADMOB_BANNER_ID -or
    -not $admob.ADMOB_INTERSTITIAL_ID) {
    throw 'Required Supabase, Google, or AdMob build configuration is missing.'
}

$env:ADMOB_APP_ID = $admob.ADMOB_APP_ID
& $dart "--packages=$flutterPackages" $flutterSnapshot run -d $DeviceId --release `
    "--dart-define=SUPABASE_URL=$($supabase.SUPABASE_URL)" `
    "--dart-define=SUPABASE_PUBLISHABLE_KEY=$($supabase.SUPABASE_ANON_KEY)" `
    "--dart-define=GOOGLE_WEB_CLIENT_ID=$($webClient.client_id)" `
    "--dart-define=ADMOB_BANNER_ID=$($admob.ADMOB_BANNER_ID)" `
    "--dart-define=ADMOB_INTERSTITIAL_ID=$($admob.ADMOB_INTERSTITIAL_ID)" `
    "--dart-define=CLOUD_BACKUP_TEST_BYPASS=true"

