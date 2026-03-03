# Networking - DNS, TLS y flujo de trafico

Descripcion de como se enruta el trafico hacia las apps del homelab, tanto desde internet como desde la LAN.

---

## Dominio y DNS

- **Dominio**: `negri.es` (gestionado en Cloudflare)
- **Wildcard TLS**: `*.negri.es` (cert-manager + Let's Encrypt DNS-01)
- **DDNS**: `ddns.negri.es` apunta a la IP publica del router (actualizado por cliente DDNS)
- **DNS local**: Pi-hole en `192.168.1.7`

## Flujo de trafico

### App publica (acceso desde internet)

```
Usuario externo
      │
      ▼
 Cloudflare CDN/WAF
 (blog.negri.es → CNAME → ddns.negri.es)
      │  proxied, proteccion DDoS
      ▼
 Router (IP publica)
      │  port forward 443 → 192.168.1.7:443
      ▼
 Traefik (192.168.1.7:443)
      │  Host(`blog.negri.es`)
      │  TLS: wildcard cert *.negri.es
      │  Middlewares: security-headers
      ▼
 Pod de la app (k3s)
```

### App local (acceso solo LAN)

```
Usuario en LAN
      │
      ▼
 Pi-hole DNS
 (grafana.negri.es → A → 192.168.1.7)
      │
      ▼
 Traefik (192.168.1.7:443)
      │  Host(`grafana.negri.es`)
      │  TLS: wildcard cert *.negri.es
      │  Middlewares: local-network-only, security-headers
      ▼
 Pod de la app (k3s)
```

## Registros DNS

Los registros se gestionan con Terraform (`terraform/dns/`). Ver [terraform-dns.md](terraform-dns.md).

| Tipo de app | Proveedor | Tipo registro | Destino |
|-------------|-----------|---------------|---------|
| `public` | Cloudflare | CNAME (proxied) | `ddns.negri.es` |
| `local` | Pi-hole | A | `192.168.1.7` |

## TLS / Certificados

- **ClusterIssuer**: `letsencrypt-staging` y `letsencrypt-prod`
- **Challenge**: DNS-01 via Cloudflare API (funciona sin abrir puerto 80)
- **Certificate**: `wildcard-negri-es` en namespace `traefik`
- **Secret**: `wildcard-negri-es-tls` (namespace `traefik`)
- **TLSStore default**: todas las IngressRoutes usan el wildcard automaticamente

El flujo de emision del certificado:

```
cert-manager → crea registro TXT _acme-challenge.negri.es en Cloudflare
            → Let's Encrypt verifica el TXT
            → emite certificado wildcard *.negri.es
            → cert-manager guarda en Secret wildcard-negri-es-tls
            → TLSStore default lo usa para todas las IngressRoutes
```

## Middlewares de Traefik

### `local-network-only`

Bloquea todo trafico que no venga de redes privadas RFC1918:

```
192.168.0.0/16
10.0.0.0/8
172.16.0.0/12
```

Aplica a apps locales para prevenir acceso desde internet.

### `security-headers`

Headers de seguridad para todas las apps:

- `Strict-Transport-Security` (HSTS)
- `X-Frame-Options: DENY`
- `X-Content-Type-Options: nosniff`
- `Referrer-Policy: strict-origin-when-cross-origin`

### `cloudflare-real-ip`

Configura `forwardedHeaders` con los rangos IP de Cloudflare para que Traefik vea la IP real del cliente en lugar de la IP del proxy de Cloudflare.

## Puertos

| Puerto | Servicio | Descripcion |
|--------|----------|-------------|
| 443 | Traefik | HTTPS (TLS termination) |
| 6443 | k3s API | Kubernetes API server |
| 10250 | kubelet | Metricas de nodos |

## Pi-hole como DNS resolver

Pi-hole actua como DNS resolver de la LAN. Los dispositivos de la red usan Pi-hole como DNS primario:

1. Resuelve `*.negri.es` para apps locales (registros A gestionados por Terraform)
2. Bloquea publicidad/trackers (funcion principal de Pi-hole)
3. Resuelve el resto de queries via upstream DNS

Configuracion recomendada del router: DHCP asigna `192.168.1.7` como DNS primario.
