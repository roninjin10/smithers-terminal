# Smithers shell integration
export module smithers {
  def has_feature [feature: string] {
    $feature in ($env.SMITHERS_SHELL_FEATURES | default "" | split row ',')
  }

  # Wrap `sudo` to preserve Smithers's TERMINFO environment variable
  export def --wrapped sudo [
    ...args  # Arguments to pass to `sudo`
  ] {
    mut sudo_args = $args

    if (has_feature "sudo") {
        # Extract just the sudo options (before the command)
        let sudo_options = ($args | take until {|arg|
            not (($arg | str starts-with "-") or ($arg | str contains "="))
        })

        # Prepend TERMINFO preservation flag if not using sudoedit
        if (not ("-e" in $sudo_options or "--edit" in $sudo_options)) {
            $sudo_args = ($args | prepend "--preserve-env=TERMINFO")
        }
    }

    ^sudo ...$sudo_args
  }
}

# Clean up XDG_DATA_DIRS by removing SMITHERS_SHELL_INTEGRATION_XDG_DIR
if 'SMITHERS_SHELL_INTEGRATION_XDG_DIR' in $env {
  if 'XDG_DATA_DIRS' in $env {
    $env.XDG_DATA_DIRS = ($env.XDG_DATA_DIRS | str replace $"($env.SMITHERS_SHELL_INTEGRATION_XDG_DIR):" "")
  }
  hide-env SMITHERS_SHELL_INTEGRATION_XDG_DIR
}
