#!/usr/bin/env bash
################################################################################
# psad-docker-setup.sh
# 
# Setup and maintain psad + iptables rules for Docker containers
# This script ensures all containers (current and future) are monitored and
# protected against outbound port scans
#
# Usage: sudo /usr/local/sbin/psad-docker-setup.sh
################################################################################

set -e

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging functions
log_info() {
  echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
  echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warn() {
  echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
  echo -e "${RED}[ERROR]${NC} $1"
}

# Check if running as root
if [[ $EUID -ne 0 ]]; then
   log_error "This script must be run as root"
   exit 1
fi

log_info "Starting psad Docker firewall setup..."

################################################################################
# 1. Verify prerequisites
################################################################################
log_info "Verifying prerequisites..."

# Check if iptables is installed
if ! command -v iptables &> /dev/null; then
  log_error "iptables is not installed"
  exit 1
fi
log_success "iptables found"

# Check if Docker is installed and running
if ! command -v docker &> /dev/null; then
  log_warn "Docker not found, but rules will still apply to future containers"
else
  if ! systemctl is-active --quiet docker; then
    log_warn "Docker service is not running"
  else
    log_success "Docker service is running"
  fi
fi

# Check if psad is installed
if ! command -v psad &> /dev/null; then
  log_warn "psad not found. Install with: sudo apt install psad"
else
  log_success "psad found"
fi

################################################################################
# 2. Create logging chain
################################################################################
log_info "Setting up PSAD-DOCKER-LOG chain..."

# Create chain if it doesn't exist
if ! iptables -L PSAD-DOCKER-LOG -n &>/dev/null; then
  iptables -N PSAD-DOCKER-LOG
  log_success "Created PSAD-DOCKER-LOG chain"
else
  log_info "PSAD-DOCKER-LOG chain already exists"
fi

# Flush and re-add generic logging rules
iptables -F PSAD-DOCKER-LOG
iptables -A PSAD-DOCKER-LOG -j LOG --log-prefix "PSAD-DOCKER " --log-level 4
iptables -A PSAD-DOCKER-LOG -j RETURN
log_success "Configured logging rules"

################################################################################
# 3. Ensure DOCKER-USER chain calls logging chain first
################################################################################
log_info "Configuring DOCKER-USER chain..."

# Create DOCKER-USER chain if it doesn't exist (Docker usually creates it)
if ! iptables -L DOCKER-USER -n &>/dev/null; then
  iptables -N DOCKER-USER
  log_info "Created DOCKER-USER chain"
fi

# Insert logging chain at the beginning of DOCKER-USER (position 1)
if iptables -C DOCKER-USER -j PSAD-DOCKER-LOG 2>/dev/null; then
  # Rule exists, delete and re-add at position 1
  iptables -D DOCKER-USER -j PSAD-DOCKER-LOG
fi
iptables -I DOCKER-USER 1 -j PSAD-DOCKER-LOG
log_success "DOCKER-USER chain now logs all container traffic"

################################################################################
# 4. Add scan-burst detection rules
################################################################################
log_info "Setting up outbound scan detection rules..."

# Mark new outbound TCP connections
if ! iptables -C DOCKER-USER -p tcp -m state --state NEW \
  -m recent --name psad_outscan --set 2>/dev/null; then
  iptables -A DOCKER-USER -p tcp -m state --state NEW \
    -m recent --name psad_outscan --set
  log_success "Added TCP connection tracking rule"
else
  log_info "TCP connection tracking rule already exists"
fi

# Log burst: 30+ new connections within 10 seconds
if ! iptables -C DOCKER-USER -p tcp -m state --state NEW \
  -m recent --name psad_outscan --update --seconds 10 --hitcount 30 \
  -j LOG --log-prefix "PSAD-OUTSCAN " --log-level 4 2>/dev/null; then
  iptables -A DOCKER-USER -p tcp -m state --state NEW \
    -m recent --name psad_outscan --update --seconds 10 --hitcount 30 \
    -j LOG --log-prefix "PSAD-OUTSCAN " --log-level 4
  log_success "Added outbound scan logging rule"
else
  log_info "Outbound scan logging rule already exists"
fi

# Drop burst traffic
if ! iptables -C DOCKER-USER -p tcp -m state --state NEW \
  -m recent --name psad_outscan --update --seconds 10 --hitcount 30 \
  -j DROP 2>/dev/null; then
  iptables -A DOCKER-USER -p tcp -m state --state NEW \
    -m recent --name psad_outscan --update --seconds 10 --hitcount 30 \
    -j DROP
  log_success "Added outbound scan drop rule"
else
  log_info "Outbound scan drop rule already exists"
fi

################################################################################
# 5. Persist iptables rules
################################################################################
log_info "Persisting iptables rules..."

if command -v netfilter-persistent &> /dev/null; then
  netfilter-persistent save 2>&1 | grep -v "^run-parts" || true
  log_success "Rules persisted with netfilter-persistent"
elif command -v iptables-save &> /dev/null; then
  mkdir -p /etc/iptables
  iptables-save > /etc/iptables/rules.v4
  log_success "Rules persisted with iptables-save"
else
  log_warn "No persistence tool found. Rules will not survive reboot."
fi

################################################################################
# 6. Display summary
################################################################################
log_info "Displaying iptables rules summary..."
echo ""
echo -e "${BLUE}=== DOCKER-USER Chain ===${NC}"
iptables -L DOCKER-USER -n -v | head -20
echo ""
echo -e "${BLUE}=== PSAD-DOCKER-LOG Chain ===${NC}"
iptables -L PSAD-DOCKER-LOG -n -v
echo ""

################################################################################
# 7. Verify psad is running
################################################################################
if command -v psad &> /dev/null; then
  if systemctl is-active --quiet psad; then
    log_success "psad service is running"
  else
    log_warn "psad service is not running. Start with: sudo systemctl start psad"
  fi
fi

################################################################################
# Final status
################################################################################
log_success ""
log_success "psad Docker firewall setup completed!"
log_success ""
log_success "Next steps:"
log_success "1. Monitor logs: sudo journalctl -k -f | grep PSAD"
log_success "2. Check psad status: sudo psad --Status"
log_success "3. View iptables rules: sudo iptables -L DOCKER-USER -n -v"
log_success ""

exit 0
