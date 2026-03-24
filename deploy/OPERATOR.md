# Shadow - Operator Instructions

Complete step-by-step instructions to go from a bare Raspberry Pi 4 to a running Shadow agent.

---

## What You Need

**Hardware:**
- Raspberry Pi 4 (4GB RAM)
- 32GB microSD card (A2 rated recommended)
- USB-C power supply (5V/3A, official PSU recommended)
- Ethernet cable (recommended) or WiFi credentials
- A computer with SD card reader for flashing

**Accounts / Keys:**
- Anthropic API key (https://console.anthropic.com/settings/keys) — or AWS Bedrock credentials
- Slack workspace with a bot app configured (socket mode)
- Your WireGuard VPN config file (if using remote access)

**Software on your computer:**
- Raspberry Pi Imager (https://www.raspberrypi.com/software/)
- Terminal with SSH client

---

## Step 1: Flash the SD Card

1. Insert the microSD card into your computer
2. Open **Raspberry Pi Imager**
3. Click **Choose Device** → select **Raspberry Pi 4**
4. Click **Choose OS** → select **Raspberry Pi OS (other)** → **Raspberry Pi OS Lite (64-bit)**
5. Click **Choose Storage** → select your microSD card
6. Click **Next** → when prompted, click **Edit Settings**

### OS Customisation Settings

**General tab:**
- Set hostname: `shadow`
- Set username: `pi`
- Set password: (choose a strong password, write it down)
- Configure wireless LAN: (fill in if no Ethernet; skip if using Ethernet)
- Set locale settings: your timezone and keyboard layout

**Services tab:**
- Enable SSH: **checked**
- Use password authentication: **checked** (we'll switch to key-only later)

7. Click **Save** → **Yes** to apply customisation → **Yes** to confirm write
8. Wait for write and verification to complete
9. Eject the SD card

---

## Step 2: First Boot

1. Insert the SD card into the Raspberry Pi
2. Connect Ethernet cable (if using wired)
3. Connect power supply — the Pi will boot automatically
4. Wait ~60 seconds for first boot to complete

### Find the Pi on your network

From your computer:
```bash
# Option A: mDNS (works on most networks)
ping shadow.local

# Option B: check your router's DHCP client list for 'shadow'

# Option C: scan your network
nmap -sn 192.168.1.0/24 | grep -B2 -i raspberry
```

### SSH into the Pi

```bash
ssh pi@shadow.local
```

Enter the password you set in the Imager.

---

## Step 3: Copy Shadow Files to the Pi

From **your computer** (not the Pi), open a new terminal:

```bash
cd /path/to/open-claw
scp -r deploy/ pi@shadow.local:/home/pi/shadow/
```

This copies all config files, scripts, and compose files to the Pi.

---

## Step 4: Create Slack App

1. Go to https://api.slack.com/apps and click **Create New App** > **From scratch**
2. Name it `Shadow`, select your workspace, click **Create App**

### Enable Socket Mode
3. Go to **Socket Mode** (left sidebar), toggle **Enable Socket Mode**
4. Create an app-level token: name it `shadow-socket`, scope `connections:write`, click **Generate**
5. Copy the `xapp-...` token — this is your `SLACK_APP_TOKEN`

### Add Bot Permissions
6. Go to **OAuth & Permissions**, scroll to **Bot Token Scopes**, add:
   - `app_mentions:read`
   - `channels:history`
   - `channels:read`
   - `chat:write`
   - `groups:history`
   - `groups:read`
   - `im:history`
   - `im:read`
   - `im:write`
   - `users:read`
   - `files:read`
   - `files:write`

### Enable Events
7. Go to **Event Subscriptions**, toggle **Enable Events**
8. Under **Subscribe to bot events**, add:
   - `app_mention`
   - `message.channels`
   - `message.groups`
   - `message.im`

### Install to Workspace
9. Go to **Install App** (left sidebar), click **Install to Workspace**, authorize
10. Copy the `xoxb-...` token — this is your `SLACK_BOT_TOKEN`

### Invite the Bot
11. In Slack, invite Shadow to your channel: `/invite @Shadow`

---

## Step 5: Configure Environment

Back on the Pi (SSH session):

```bash
cd /home/pi/shadow
cp .env.example .env
```

Generate a gateway token:
```bash
openssl rand -hex 32
```

Edit the environment file:
```bash
nano .env
```

Fill in these values:
```
TZ=America/New_York              # Your timezone
OPENCLAW_GATEWAY_TOKEN=<paste the token you just generated>
ANTHROPIC_API_KEY=sk-ant-...     # Your Anthropic API key
SLACK_BOT_TOKEN=xoxb-...        # Your Slack bot token
SLACK_APP_TOKEN=xapp-...        # Your Slack app token
```

Save and exit (`Ctrl+X`, then `Y`, then `Enter`).

---

## Step 6: Run Setup

```bash
cd /home/pi/shadow
sudo bash scripts/setup.sh
```

This will:
- Update system packages
- Set GPU memory to 16MB (headless optimization)
- Install Docker Engine + Compose
- Configure zram compressed swap (replaces SD card swap)
- Set up tmpfs mounts for /tmp, /var/log, /var/tmp
- Add noatime to root filesystem
- Install and enable UFW firewall
- Install WireGuard tools
- Create directory structure with proper permissions
- Install the Shadow systemd service

The script is idempotent — safe to re-run if interrupted.

When complete, you'll see a summary of next steps.

---

## Step 7: Configure WireGuard (Optional)

If you have a WireGuard VPN server and want remote access:

```bash
# Copy your WireGuard client config to the Pi
# From your computer:
scp /path/to/wg0.conf pi@shadow.local:/tmp/wg0.conf

# On the Pi:
sudo cp /tmp/wg0.conf /etc/wireguard/wg0.conf
sudo chmod 600 /etc/wireguard/wg0.conf
sudo systemctl enable --now wg-quick@wg0
```

Verify:
```bash
sudo wg show
```

You should see your WireGuard interface with a peer and handshake.

---

## Step 8: Reboot

```bash
sudo reboot
```

Wait ~60 seconds, then reconnect:
```bash
ssh pi@shadow.local
```

The reboot applies: GPU memory reduction, tmpfs mounts, noatime, and zram swap.

### Verify system optimizations

```bash
# GPU memory
vcgencmd get_mem gpu
# Expected: gpu=16M

# zram swap
swapon --show
# Expected: /dev/zram0 partition ... [priority 100]

# tmpfs mounts
df -h /tmp /var/log /var/tmp
# Expected: tmpfs for all three

# UFW
sudo ufw status
# Expected: Status: active, with SSH + 38745 + wg0 rules

# Docker
docker --version
# Expected: Docker version 2x.x.x
```

---

## Step 9: Start Shadow

```bash
cd /home/pi/shadow
docker compose up -d
```

First run will pull the image (~1-1.5 GB). This takes 5-15 minutes depending on your internet speed.

Monitor startup:
```bash
docker compose logs -f shadow
```

Wait for the Gateway to report healthy. You should see log output indicating the gateway is listening on port 38745.

---

## Step 10: Verify Slack Connection

The Slack bot connects automatically via socket mode using the tokens in `.env`.

Check readiness:
```bash
curl http://localhost:38745/readyz
# Expected: {"ready":true,"failing":[]}
```

If Slack shows as failing, verify your `SLACK_BOT_TOKEN` and `SLACK_APP_TOKEN` in `.env` are correct, then restart:
```bash
docker compose restart
```

---

## Step 11: Verify Everything

```bash
# Gateway health
curl http://localhost:38745/healthz
# Expected: 200 OK response

# Container resource usage
docker stats shadow --no-stream
# Expected: <1GB memory, low CPU

# Full health check
bash /home/pi/shadow/scripts/health-check.sh
# Expected: Status: ALL OK

# Send a test message to Shadow in your Slack channel
# Expected: AI response within a few seconds
```

---

## Step 12: Install Scheduled Tasks

```bash
crontab /home/pi/shadow/crontab.shadow
```

Verify:
```bash
crontab -l
```

This installs:
| Schedule | Task |
|----------|------|
| Every 5 min | Health check |
| Daily 2:00 AM | Config + database backup |
| Sunday 3:00 AM | Pull latest image + restart if updated |
| Daily 4:00 AM | Container restart (memory reclaim) |

---

## Step 13: Harden SSH (Recommended)

Set up key-based authentication and disable passwords:

From **your computer**:
```bash
# Copy your SSH key to the Pi (if not already done)
ssh-copy-id pi@shadow.local
```

Verify you can log in without a password:
```bash
ssh pi@shadow.local
```

Then on the Pi, disable password authentication:
```bash
sudo nano /etc/ssh/sshd_config
```

Find and change:
```
PasswordAuthentication no
```

Restart SSH:
```bash
sudo systemctl restart sshd
```

---

## Done

Shadow is now running. You can message it via Slack.

---

## Day-to-Day Operations

### View logs
```bash
ssh pi@shadow.local
cd /home/pi/shadow
docker compose logs -f shadow          # Live logs
docker compose logs --tail=100 shadow  # Last 100 lines
```

### Restart Shadow
```bash
ssh pi@shadow.local
cd /home/pi/shadow && docker compose restart
```

### Manual update
```bash
ssh pi@shadow.local
bash /home/pi/shadow/scripts/update.sh
```

### Manual backup
```bash
ssh pi@shadow.local
bash /home/pi/shadow/scripts/backup.sh
# Backups saved to /home/pi/shadow/backups/
```

### Check system health
```bash
ssh pi@shadow.local
bash /home/pi/shadow/scripts/health-check.sh
```

### Check health logs
```bash
ssh pi@shadow.local
cat /tmp/shadow-health.log | tail -20
```

### Stop Shadow
```bash
ssh pi@shadow.local
cd /home/pi/shadow && docker compose down
```

### Reboot Pi
```bash
ssh pi@shadow.local
sudo reboot
# Shadow auto-starts after boot via systemd
```

---

## Troubleshooting

### Shadow container won't start
```bash
docker compose logs shadow | tail -30
# Look for error messages about missing config or API keys
```

### Slack disconnects
Slack socket mode may disconnect due to token rotation or network issues.
```bash
# Check readiness
curl -s http://localhost:38745/readyz
# If slack is in "failing", verify tokens in .env and restart:
cd /home/pi/shadow
docker compose restart
```

### High memory usage
```bash
docker stats shadow --no-stream
# If >2.5GB, restart:
docker compose restart
```

### SD card running low on space
```bash
df -h /
# Clean old Docker images:
docker image prune -f
# Check backup size:
du -sh /home/pi/shadow/backups/
```

### Can't reach Shadow from outside home
- Verify WireGuard: `sudo wg show` (should show recent handshake)
- Verify UFW allows wg0: `sudo ufw status`
- Verify Gateway is listening: `ss -tlnp | grep 38745`

### CPU throttling
```bash
vcgencmd get_throttled
# 0x0 = no throttling
# If throttled, check power supply and add heatsink/fan
cat /sys/class/thermal/thermal_zone0/temp
# Divide by 1000 for °C — should be <75°C
```
