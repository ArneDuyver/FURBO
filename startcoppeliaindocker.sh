#!/bin/bash
# RUN IT WITH:
# chmod +x startcoppeliaindocker.sh
# ./startcoppeliaindocker.sh

echo "Opening shell in furbo-app container..."
echo ""
echo "To start CoppeliaSim, type:"
echo "  coppeliaSim &"
echo ""

docker exec -it furbo-app bash
