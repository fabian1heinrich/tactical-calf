machine:
  network:
    interfaces:
      - deviceSelector:
          hardwareAddr: {{ .Node.Data.mac }}
        dhcp: false
        addresses:
          - {{ .Node.IP }}/24
