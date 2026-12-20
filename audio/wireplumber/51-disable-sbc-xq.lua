-- SBC-XQ off: the IKEA BLOMPRAKT speaker buzzed and WirePlumber kept falling back to it.
-- It has to leave the codec list too, or speakers reconnect with it and end up on profile "off".
-- Delete this file and run "systemctl --user restart wireplumber" to undo.
bluez_monitor.properties["bluez5.enable-sbc-xq"] = false
bluez_monitor.properties["bluez5.codecs"] = "[ sbc aac ldac aptx aptx_hd aptx_ll aptx_ll_duplex faststream faststream_duplex ]"
