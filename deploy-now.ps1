# deploy-now.ps1 - commit only the files that differ from GitHub main, in one commit.
# No git, no Node needed. Netlify rebuilds automatically when the commit lands.
# Usage: put a GitHub PAT (Contents: read & write) in .github-token (one line, no quotes), then:
#   powershell -ExecutionPolicy Bypass -File .\deploy-now.ps1
param(
    [string]$Owner = "dzodi1021-lgtm",
    [string]$Repo = "darksonwebsite",
    [string]$Branch = "main"
)

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$api = "https://api.github.com/repos/$Owner/$Repo"
$tokenFile = Join-Path $PSScriptRoot ".github-token"
$token = ""
if (Test-Path $tokenFile) { $token = (Get-Content $tokenFile -Raw).Trim() }

$headers = @{ "User-Agent" = "deploy-now"; "Accept" = "application/vnd.github+json" }
if ($token) { $headers["Authorization"] = "Bearer $token" }

# ---------- remote state ----------
$ref = Invoke-RestMethod -Uri "$api/git/ref/heads/$Branch" -Headers $headers
$commitSha = $ref.object.sha
$commit = Invoke-RestMethod -Uri "$api/git/commits/$commitSha" -Headers $headers
$baseTreeSha = $commit.tree.sha
$treeResp = Invoke-RestMethod -Uri "$api/git/trees/$baseTreeSha`?recursive=1" -Headers $headers
$remote = @{}
foreach ($t in $treeResp.tree) { if ($t.type -eq "blob") { $remote[$t.path] = $t.sha } }

# ---------- local state ----------
$root = (Get-Location).Path
$sha1 = [System.Security.Cryptography.SHA1]::Create()
$local = [ordered]@{}
foreach ($f in Get-ChildItem -Recurse -File -Force) {
    $rel = $f.FullName.Substring($root.Length + 1) -replace '\\', '/'
    if ($rel -match '^(node_modules|\.next|\.git|\.netlify|\.vercel|\.open-next|\.wrangler)/') { continue }
    if ($rel -match '\.(log|pid)$') { continue }
    if ($rel -match '(^|/)\.env' -and $rel -ne '.env.example') { continue }
    if ($rel -eq '.github-token' -or $rel -eq 'next-env.d.ts' -or $rel -match '\.tsbuildinfo$') { continue }
    $bytes = [IO.File]::ReadAllBytes($f.FullName)
    $hdr = [Text.Encoding]::ASCII.GetBytes("blob $($bytes.Length)`0")
    $all = New-Object byte[] ($hdr.Length + $bytes.Length)
    [Array]::Copy($hdr, 0, $all, 0, $hdr.Length)
    [Array]::Copy($bytes, 0, $all, $hdr.Length, $bytes.Length)
    $sha = ([BitConverter]::ToString($sha1.ComputeHash($all)) -replace '-', '').ToLower()
    $local[$rel] = $sha
}

$changed = @()
foreach ($k in $local.Keys) {
    if (-not $remote.ContainsKey($k)) { $changed += "A $k" }
    elseif ($remote[$k] -ne $local[$k]) { $changed += "M $k" }
}
foreach ($k in $remote.Keys) {
    if (-not $local.Contains($k)) { $changed += "D $k" }
}

if ($changed.Count -eq 0) {
    Write-Host "Nothing to push - local folder matches GitHub $Branch ($commitSha.Substring(0,7))."
    exit 0
}

Write-Host "Changes vs GitHub $Branch ($($commitSha.Substring(0,7))):"
$changed | ForEach-Object { Write-Host "  $_" }

if (-not $token) {
    Write-Host ""
    Write-Host "Missing .github-token next to this script. Create a PAT (Contents: read & write) and paste it there (one line)."
    exit 1
}

# ---------- build one commit through the Git Data API ----------
$blobs = @{}
foreach ($k in $local.Keys) {
    if ($remote.ContainsKey($k) -and $remote[$k] -eq $local[$k]) { continue }
    $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root $k)))
    $body = @{ content = $b64; encoding = "base64" } | ConvertTo-Json -Compress
    $res = Invoke-RestMethod -Uri "$api/git/blobs" -Method Post -Headers $headers -ContentType "application/json" -Body $body
    $blobs[$k] = $res.sha
}

$entries = @()
foreach ($k in $blobs.Keys) {
    $entries += @{ path = $k; mode = "100644"; type = "blob"; sha = $blobs[$k] }
}
foreach ($k in $remote.Keys) {
    if (-not $local.Contains($k)) {
        $entries += @{ path = $k; mode = "100644"; type = "blob"; sha = $null }
    }
}

$treeBody = @{ base_tree = $baseTreeSha; tree = $entries } | ConvertTo-Json -Depth 10 -Compress
$newTree = Invoke-RestMethod -Uri "$api/git/trees" -Method Post -Headers $headers -ContentType "application/json" -Body $treeBody

$msg = "Deploy from local folder: " + (($changed | ForEach-Object { $_.Substring(2) }) -join ", ")
$commitBody = @{ message = $msg; tree = $newTree.sha; parents = @($commitSha) } | ConvertTo-Json -Depth 10 -Compress
$newCommit = Invoke-RestMethod -Uri "$api/git/commits" -Method Post -Headers $headers -ContentType "application/json" -Body $commitBody

$refBody = @{ sha = $newCommit.sha; force = $false } | ConvertTo-Json -Compress
$null = Invoke-RestMethod -Uri "$api/git/refs/heads/$Branch" -Method Patch -Headers $headers -ContentType "application/json" -Body $refBody

Write-Host ""
Write-Host "Pushed $($blobs.Count) file(s) to $Owner/$Repo@$Branch -> $($newCommit.sha.Substring(0,7))"
Write-Host "Netlify should start a deploy in a few seconds. Watch: https://app.netlify.com/sites/darksonwebsite/deploys"
