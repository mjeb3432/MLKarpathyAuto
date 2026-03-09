param(
    [ValidateSet("prepare-only", "smoke", "baseline")]
    [string]$Mode = "smoke",
    [string]$NotebookBranch = "",
    [string]$TargetBranch = "",
    [string]$NotebookPath = "colab/colab_free_gpu.ipynb",
    [switch]$PushTargetBranch,
    [switch]$PrintOnly,
    [switch]$OpenBrowser
)

$ErrorActionPreference = "Stop"

function Get-GitOutput {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Args
    )

    $output = & git @Args 2>$null
    if ($LASTEXITCODE -ne 0) {
        throw "git $($Args -join ' ') failed."
    }
    return ($output | Out-String).Trim()
}

function Get-GitHubRepoPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RemoteUrl
    )

    if ($RemoteUrl -match '^https://github\.com/(?<path>[^/]+/[^/]+?)(?:\.git)?$') {
        return $matches.path
    }
    if ($RemoteUrl -match '^git@github\.com:(?<path>[^/]+/[^/]+?)(?:\.git)?$') {
        return $matches.path
    }
    throw "Could not parse a GitHub owner/repo from remote URL: $RemoteUrl"
}

$repoRoot = Get-GitOutput -Args @("rev-parse", "--show-toplevel")
Set-Location $repoRoot

if (-not $TargetBranch) {
    $TargetBranch = Get-GitOutput -Args @("branch", "--show-current")
}
if (-not $TargetBranch) {
    throw "Could not determine the target branch."
}
if (-not $NotebookBranch) {
    $NotebookBranch = $TargetBranch
}

$originUrl = Get-GitOutput -Args @("remote", "get-url", "origin")
$repoPath = Get-GitHubRepoPath -RemoteUrl $originUrl
$colabUrl = "https://colab.research.google.com/github/$repoPath/blob/$NotebookBranch/$NotebookPath"
$githubBranchUrl = "https://github.com/$repoPath/tree/$TargetBranch"

$statusLines = & git status --porcelain
$isDirty = $LASTEXITCODE -eq 0 -and [string]::Join("", $statusLines).Length -gt 0

if ($PushTargetBranch) {
    if ($isDirty) {
        Write-Warning "The worktree has uncommitted changes. Colab will only see committed changes already pushed to origin/$TargetBranch."
    }
    & git push -u origin $TargetBranch
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to push branch '$TargetBranch' to origin."
    }
}

$remoteBranchExists = $false
& git ls-remote --exit-code --heads origin $TargetBranch *> $null
if ($LASTEXITCODE -eq 0) {
    $remoteBranchExists = $true
}

$message = @"
Colab notebook URL:
$colabUrl

Target repo branch for the notebook's config cell:
BRANCH = "$TargetBranch"
RUN_MODE = "$Mode"

GitHub target branch URL:
$githubBranchUrl

Remote branch exists:
$remoteBranchExists
"@

try {
    Set-Clipboard -Value $message
}
catch {
    Write-Warning "Could not copy Colab instructions to the clipboard."
}

Write-Host $message

if ($OpenBrowser -and -not $PrintOnly) {
    Start-Process $colabUrl
}
