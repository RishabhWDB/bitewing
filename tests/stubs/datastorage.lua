os.execute("mkdir -p /tmp/kosettings /tmp/kodata")
return { getSettingsDir = function() return "/tmp/kosettings" end, getDataDir = function() return "/tmp/kodata" end }
