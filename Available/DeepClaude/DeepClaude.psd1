@{
    RootModule = 'DeepClaude.psm1'
    ModuleVersion = '1.2.0'
    GUID = '3b8e5f1a-7c24-4d90-a6e3-91d5c2f08b47'
    Author = 'Travis Haley'
    CompanyName = 'Personal'
    Copyright = '(c) 2026 Travis Haley. All rights reserved.'
    Description = 'DeepClaude - runs Claude Code against DeepSeek via its Anthropic-compatible endpoint, for one session, with the API key read from outside the repo.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @('Start-DeepClaude')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @('deepclaude')
    PrivateData = @{
        PSData = @{
            Tags = @('AI', 'Claude', 'DeepSeek')
            ReleaseNotes = @'
Version 1.2.0
- The key now comes from a 1Password Environment by default, through the OpEnv module (openv). It is injected into the claude process only and never enters the PowerShell session. -OpEnvName picks the stored token (default deepclaude); the Environment must hold ANTHROPIC_AUTH_TOKEN.
- -KeyFile still works and turns the 1Password path off. With no stored token the old default key file is tried.

Version 1.1.1
- Key file may be an Export-Clixml SecureString (DPAPI-encrypted) as well as a plaintext key or NAME=key line. Fixes the multi-line header error when a Clixml file was read as plaintext.

Version 1.1.0
- Isolated by default: CLAUDE_CONFIG_DIR=~/.claude-deepseek so a DeepSeek session shares no settings, memory, rules or history with normal claude, and /model set-as-default cannot write to the shared settings.json. -ConfigDir overrides the path, -NoIsolation opts out.

Version 1.0.1
- Default fast model is now deepseek-flash (current DeepSeek id). deepseek-v4-flash is a retired legacy alias that DeepSeek still accepts and bills as Flash.

Version 1.0.0
- Start-DeepClaude: set the Anthropic-compatible env vars for DeepSeek, run claude, restore the environment on exit.
- Key read from ~/.secrets/deepseek-key.env (bare key or NAME=key), never from the repo.
- deepclaude alias, -DryRun (key masked), optional -ConfigDir for full isolation.
'@
        }
    }
}
