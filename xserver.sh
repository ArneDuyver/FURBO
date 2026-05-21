#!/bin/bash
# RUN IT WITH:
# chmod +x xserver.sh
# ./xserver.sh start
# ./xserver.sh stop

ACTION=${1:-}

if [[ "$ACTION" != "start" && "$ACTION" != "stop" ]]; then
    echo "Usage: $0 start|stop"
    exit 1
fi

start_xserver() {
    echo "Granting Docker access to the X11 server..."
    xhost +local:docker

    echo ""
    echo "DISPLAY is set to: $DISPLAY"
    echo ""
    echo "You can now run:"
    echo "  docker compose up --build   (first time)"
    echo "  docker compose up           (subsequent runs)"
    echo ""
    echo "Inside the container, start CoppeliaSim with:"
    echo "  coppeliaSim &"
}

stop_xserver() {
    echo "Revoking Docker access to the X11 server..."
    xhost -local:docker
    echo "Done."
    echo ""
    echo "You can now run:"
    echo "  docker compose down"
}

case "$ACTION" in
    start) start_xserver ;;
    stop)  stop_xserver ;;
esac

echo ""
echo "All done."
