# Uso: source lan-ip.sh; HOST="$(lan_ip)"
# IPv4 da LAN deste Mac: HOST_IP (se definida) ou o IP da interface da rota padrão
# (`ipconfig getifaddr`). Vazio se não houver rede; os scripts tratam isso como "skip".
lan_ip() {
  if [[ -n "${HOST_IP:-}" ]]; then echo "$HOST_IP"; return; fi
  local iface
  iface="$(route -n get default 2>/dev/null | awk '/interface:/ {print $2; exit}')"
  [[ -n "$iface" ]] && ipconfig getifaddr "$iface" 2>/dev/null
  return 0
}
