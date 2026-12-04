export-env {
  if $env.ZOXIDE_FZF_CUSTOM_PREVIEW? != null {
    $env.YAZI_ZOXIDE_OPTS = $"--preview='($env.ZOXIDE_FZF_CUSTOM_PREVIEW)'"
  }
}

export def --wrapped --env y [...args] {
	let tmp = (mktemp -t "yazi-cwd.XXXXXX")
	^yazi ...$args --cwd-file $tmp
	let cwd = (open $tmp)
	if $cwd != $env.PWD and ($cwd | path exists) {
		cd $cwd
	}
	rm -fp $tmp
}

export def --wrapped yp [...args] {
  let tmp = (mktemp)
  ^yazi ...$args --cwd-file $tmp
  let cwd = (open $tmp)
	rm -fp $tmp
  if ($cwd | is-empty) or not ($cwd | path exists) {
    null
  } else {
    $cwd | path expand
  }
}
