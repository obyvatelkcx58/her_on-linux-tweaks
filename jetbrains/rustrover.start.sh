#!/bin/bash

sudo chown root:root ~/.local/share/JetBrains/Toolbox/apps/rustrover/jbr/lib/chrome-sandbox
sudo chmod 4755 ~/.local/share/JetBrains/Toolbox/apps/rustrover/jbr/lib/chrome-sandbox

cd ~/.local/share/JetBrains/Toolbox/apps/rustrover/bin
sh rustrover.sh
