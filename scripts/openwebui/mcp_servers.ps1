# Windows port of scripts/openwebui/mcp_servers.sh (MVP: no Brave bridge).
# Dot-source from start_openwebui.ps1. Connected servers stay per-chat opt-in.

$BonsaiWebSearch = if ($env:BONSAI_WEB_SEARCH) { $env:BONSAI_WEB_SEARCH.ToLowerInvariant() } else { "auto" }
if ($BonsaiWebSearch -notin @("auto", "parallel", "brave", "none")) {
    throw "Unknown BONSAI_WEB_SEARCH='$BonsaiWebSearch'. Valid values: auto, parallel, brave, none"
}

$McpSearch = $null
$McpIds = "huggingface,deepwiki"
$SearchNote = "off (BONSAI_WEB_SEARCH=none)."

if ($BonsaiWebSearch -eq "none") {
    # No search connection.
} elseif ($BonsaiWebSearch -eq "brave") {
    Write-Host "[WARN] BONSAI_WEB_SEARCH=brave is not supported by the Windows MVP yet; using Parallel Search instead." -ForegroundColor Yellow
    $BonsaiWebSearch = "parallel"
}

if ($BonsaiWebSearch -in @("auto", "parallel")) {
    # Keyless Parallel Search MCP. Per-chat opt-in, like the shell launcher.
    $McpSearch = [ordered]@{
        id          = "parallel"
        type        = "mcp"
        url         = "https://search.parallel.ai/mcp"
        path        = ""
        auth_type   = "none"
        key         = ""
        headers     = [ordered]@{ "User-Agent" = "BonsaiDemo/0.1.0" }
        config      = [ordered]@{
            enable        = $true
            access_grants = @([ordered]@{ principal_type = "user"; principal_id = "*"; permission = "read" })
        }
        info        = [ordered]@{
            id          = "parallel"
            name        = "Parallel Search"
            description = "Search the public web and fetch pages, no API key required"
        }
    }
    $McpIds = "$McpIds,parallel"
    $SearchNote = "Parallel Search MCP (keyless free tier). Queries leave this machine and go to parallel.ai. Pick 'Parallel Search' from the chat tool menu; BONSAI_WEB_SEARCH=none removes it."
}

$Access = @([ordered]@{ principal_type = "user"; principal_id = "*"; permission = "read" })
$Connections = @(
    [ordered]@{
        id        = "huggingface"
        type      = "mcp"
        url       = "https://huggingface.co/mcp"
        path      = ""
        auth_type = "none"
        key       = ""
        config    = [ordered]@{ enable = $true; access_grants = $Access }
        info      = [ordered]@{ id = "huggingface"; name = "Hugging Face"; description = "Search models, datasets and Spaces on the HF Hub" }
    },
    [ordered]@{
        id        = "deepwiki"
        type      = "mcp"
        url       = "https://mcp.deepwiki.com/mcp"
        path      = ""
        auth_type = "none"
        key       = ""
        config    = [ordered]@{ enable = $true; access_grants = $Access }
        info      = [ordered]@{ id = "deepwiki"; name = "DeepWiki"; description = "Ask questions about any public GitHub repository" }
    }
)
if ($McpSearch) { $Connections += $McpSearch }

$env:TOOL_SERVER_CONNECTIONS = ConvertTo-Json -InputObject $Connections -Depth 12 -Compress
$env:BONSAI_MCP_IDS = $McpIds
$env:BONSAI_WEB_SEARCH_NOTE = $SearchNote
