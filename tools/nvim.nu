# Open individual arguments or lists of arguments without requiring explicit spreading.
export def --wrapped main [...args] {
  ^nvim ...($args | flatten)
}

export alias v = main
export alias vim = main