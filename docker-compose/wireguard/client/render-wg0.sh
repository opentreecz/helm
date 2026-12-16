#!/bin/bash
# Renders /config/wg_confs/wg0.conf from CLIENT_* env vars (mirrors the wg0.conf Secret of
# charts/wireguard in client mode), then starts the image's normal init.
set -e

if [[ -n "${CLIENT_PRIVATE_KEY}" ]]; then
    if [[ -z "${CLIENT_PUBLIC_KEY}" ]]; then
        echo "render-wg0: CLIENT_PUBLIC_KEY (server public key) is required" >&2
        exit 1
    fi
    mkdir -p /config/wg_confs
    umask 077
    {
        echo "[Interface]"
        echo "PrivateKey = ${CLIENT_PRIVATE_KEY}"
        echo "Address = ${CLIENT_ADDRESS}"
        echo "DNS = ${CLIENT_DNS}"
        echo "MTU = ${CLIENT_MTU}"
        [[ -n "${CLIENT_PRE_UP}" ]] && echo "PreUp = ${CLIENT_PRE_UP}"
        [[ -n "${CLIENT_POST_UP}" ]] && echo "PostUp = ${CLIENT_POST_UP}"
        [[ -n "${CLIENT_PRE_DOWN}" ]] && echo "PreDown = ${CLIENT_PRE_DOWN}"
        [[ -n "${CLIENT_POST_DOWN}" ]] && echo "PostDown = ${CLIENT_POST_DOWN}"
        echo
        echo "[Peer]"
        echo "PublicKey = ${CLIENT_PUBLIC_KEY}"
        [[ -n "${CLIENT_PRESHARED_KEY}" ]] && echo "PresharedKey = ${CLIENT_PRESHARED_KEY}"
        echo "AllowedIPs = ${CLIENT_ALLOWED_IPS}"
        echo "PersistentKeepAlive = ${CLIENT_PERSISTENT_KEEPALIVE}"
        echo "Endpoint = ${CLIENT_ENDPOINT}"
    } > /config/wg_confs/wg0.conf
    echo "render-wg0: wrote /config/wg_confs/wg0.conf"
fi

exec /init "$@"
