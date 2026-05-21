#!/bin/bash
set -e

echo "=== FURBO container starting ==="
echo "  Flask frontend → http://localhost:5000"
echo "  To start CoppeliaSim (requires X11): coppeliaSim &"
echo "  To run simulation bridge:            python3 /furbo/complete.py"
echo ""

cd /furbo/FurboFrontend
exec python3 app.py
