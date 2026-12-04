use ./fzf.nu *
use ./nvim.nu *
use ./1password.nu *
use ./ripgrep.nu *
use ./bat.nu *
use ./visual-studio.nu *
use ./jetbrains-rider.nu *
use ./agg.nu *
use ./claude-code.nu *

# Conditional imports based on OS
use (if ($nu.os-info.name == "linux") { "./blkid.nu" } else { null })
use (if ($nu.os-info.name == "windows") { "./msys2.nu" } else { null }) *

source ./tv.nu
source ./zoxide.nu
source ./mise.nu
source ./aichat/aichat.nu
source ./starship.nu
source ./git-wt.nu
source ./worktrunk.nu
source ./zellij.nu

# Yazi needs to be configured after Zoxide
use ./yazi.nu *