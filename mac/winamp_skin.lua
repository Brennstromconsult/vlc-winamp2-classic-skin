-- Opens the Winamp skin window whenever VLC starts (VLC for macOS cannot load skins itself).
-- Turned on in VLC's settings by: extraintf=http:luaintf and lua-intf=winamp_skin
os.execute("/usr/bin/open -a '/Applications/VLC Winamp Skin.app'")
vlc.msg.info("winamp_skin: asked the skin window to open")
