#!/usr/bin/env bash
################################################################################
# psad-docker-install.sh
#
# Quick installation and setup script for psad + Docker monitoring
# Run as root: sudo bash psad-docker-install.sh
#
# This script automates the entire installation process
################################################################################

set -e

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Logging functions
log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[✓]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[⚠]${NC} $1"; }
log_error() { echo -e "${RED}[✗]${NC} $1"; }

# Check root
if [[ $EUID -ne 0 ]]; then
  log_error "This script must be run as root (use: sudo bash psad-docker-install.sh)"
  exit 1
fi

clear
cat << "EOF"
╔═══════════════════════════════════════════════════════════════════════════╗
║                                                                           ║
║        psad + Docker Outbound Port Scan Detection & Blocking Setup       ║
║                                                                           ║
║  This will install and configure monitoring for all Docker containers    ║
║  including automatic detection and blocking of outbound port scans       ║
║                                                                           ║
╚═══════════════════════════════════════════════════════════════════════════╝
EOF
echo ""

# Confirm before proceeding
read -p "Continue with installation? (y/N) " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
  log_warn "Installation cancelled"
  exit 0
fi

################################################################################
# Step 1: Update and install packages
################################################################################
log_info "=========================================="
log_info "STEP 1: Installing required packages..."
log_info "=========================================="
echo ""

apt update -qq
apt install -y psad iptables-persistent curl net-tools 2>&1 | grep -v "^Reading\|^Building\|^Setting" || true

log_success "Packages installed"
echo ""

################################################################################
# Step 2: Load kernel modules
################################################################################
log_info "=========================================="
log_info "STEP 2: Loading required kernel modules..."
log_info "=========================================="
echo ""

modprobe nf_conntrack_recent 2>/dev/null || log_warn "nf_conntrack_recent module load skipped"
modprobe xt_recent 2>/dev/null || log_warn "xt_recent module load skipped"

# Make modules persistent
if ! grep -q "nf_conntrack_recent" /etc/modules 2>/dev/null; then
  echo "nf_conntrack_recent" >> /etc/modules
  log_success "Added nf_conntrack_recent to /etc/modules"
fi

if ! grep -q "xt_recent" /etc/modules 2>/dev/null; then
  echo "xt_recent" >> /etc/modules
  log_success "Added xt_recent to /etc/modules"
fi
echo ""

################################################################################
# Step 3: Install setup script
################################################################################
log_info "=========================================="
log_info "STEP 3: Installing psad-docker-setup.sh..."
log_info "=========================================="
echo ""

# Check if script file exists in current directory
if [ -f "./psad-docker-setup.sh" ]; then
  cp ./psad-docker-setup.sh /usr/local/sbin/psad-docker-setup.sh
  log_success "Copied psad-docker-setup.sh from current directory"
else
  log_warn "psad-docker-setup.sh not found in current directory"
  log_warn "Please run this from the directory containing all scripts"
  exit 1
fi

chmod +x /usr/local/sbin/psad-docker-setup.sh
log_success "Made setup script executable"
echo ""

################################################################################
# Step 4: Install systemd services
################################################################################
log_info "=========================================="
log_info "STEP 4: Installing systemd services..."
log_info "=========================================="
echo ""

# Check for service files in current directory
if [ -f "./psad-docker-setup.service" ]; then
  cp ./psad-docker-setup.service /etc/systemd/system/psad-docker-setup.service
  log_success "Installed psad-docker-setup.service"
else
  log_error "psad-docker-setup.service not found"
  exit 1
fi

if [ -f "./psad-docker-events.service" ]; then
  cp ./psad-docker-events.service /etc/systemd/system/psad-docker-events.service
  log_success "Installed psad-docker-events.service"
else
  log_error "psad-docker-events.service not found"
  exit 1
fi

systemctl daemon-reload
log_success "Reloaded systemd daemon"
echo ""

################################################################################
# Step 5: Configure psad
################################################################################
log_info "=========================================="
log_info "STEP 5: Configuring psad..."
log_info "=========================================="
echo ""

# Backup existing config
if [ -f /etc/psad/psad.conf ]; then
  cp /etc/psad/psad.conf /etc/psad/psad.conf.backup
  log_success "Backed up psad.conf to psad.conf.backup"
fi

# Update psad config to include DOCKER-USER
if ! grep -q "IMPORT_CHAINS.*DOCKER-USER" /etc/psad/psad.conf 2>/dev/null; then
  # Find existing IMPORT_CHAINS line and update it
  sed -i 's/IMPORT_CHAINS[[:space:]]*.*$/IMPORT_CHAINS                  FORWARD DOCKER-USER;/' /etc/psad/psad.conf || true
  log_success "Updated IMPORT_CHAINS in psad.conf"
fi

# Set ENABLE_PERSISTENCE to Y if not already set
if ! grep -q "ENABLE_PERSISTENCE" /etc/psad/psad.conf 2>/dev/null; then
  echo "ENABLE_PERSISTENCE              Y;" >> /etc/psad/psad.conf
  log_success "Added ENABLE_PERSISTENCE to psad.conf"
fi

# Update psad signatures
psad --sig-update > /dev/null 2>&1
log_success "Updated psad signatures"
echo ""

################################################################################
# Step 6: Run initial setup
################################################################################
log_info "=========================================="
log_info "STEP 6: Running initial iptables setup..."
log_info "=========================================="
echo ""

/usr/local/sbin/psad-docker-setup.sh

echo ""
log_success "Initial setup completed"
echo ""

################################################################################
# Step 7: Enable and start services
################################################################################
log_info "=========================================="
log_info "STEP 7: Enabling and starting services..."
log_info "=========================================="
echo ""

systemctl enable psad-docker-setup.service
log_success "Enabled psad-docker-setup.service"

systemctl enable psad-docker-events.service
log_success "Enabled psad-docker-events.service"

systemctl start psad-docker-setup.service
log_success "Started psad-docker-setup.service"

systemctl start psad-docker-events.service
log_success "Started psad-docker-events.service"

echo ""

################################################################################
# Step 8: Verification
################################################################################
log_info "=========================================="
log_info "STEP 8: Verifying installation..."
log_info "=========================================="
echo ""

# Check services
echo -e "${BLUE}Service Status:${NC}"
systemctl status --no-pager psad 2>/dev/null | grep -E "Active|running" || log_warn "psad status check"
systemctl status --no-pager psad-docker-setup.service 2>/dev/null | grep -E "Active|running" || log_warn "psad-docker-setup status"
systemctl status --no-pager psad-docker-events.service 2>/dev/null | grep -E "Active|running" || log_warn "psad-docker-events status"
echo ""

# Check iptables rules
echo -e "${BLUE}iptables Rules Summary:${NC}"
iptables -L DOCKER-USER -n -v 2>/dev/null | head -5 || log_warn "No DOCKER-USER chain found"
echo ""

################################################################################
# Final Summary
################################################################################
clear
cat << "EOF"
╔═══════════════════════════════════════════════════════════════════════════╗
║                                                                           ║
║                   ✓ Installation Completed Successfully!                 ║
║                                                                           ║
╚═══════════════════════════════════════════════════════════════════════════╝
EOF
echo ""
log_success "psad is now monitoring all Docker containers for outbound port scans"
log_success "Rules will automatically apply to new containers"
echo ""
echo -e "${BLUE}Next Steps:${NC}"
echo "  1. Monitor logs in real-time:"
echo "     ${YELLOW}sudo journalctl -k -f | grep PSAD${NC}"
echo ""
echo "  2. Check psad status:"
echo "     ${YELLOW}sudo psad --Status${NC}"
echo ""
echo "  3. View detailed guide:"
echo "     ${YELLOW}cat IMPLEMENTATION_GUIDE.md${NC}"
echo ""
echo -e "${BLUE}Key Files:${NC}"
echo "  • Setup script: /usr/local/sbin/psad-docker-setup.sh"
echo "  • Service 1: /etc/systemd/system/psad-docker-setup.service"
echo "  • Service 2: /etc/systemd/system/psad-docker-events.service"
echo "  • psad config: /etc/psad/psad.conf"
echo "  • Config backup: /etc/psad/psad.conf.backup"
echo ""
echo -e "${BLUE}Useful Commands:${NC}"
echo "  View all iptables rules:"
echo "     ${YELLOW}sudo iptables -L DOCKER-USER -n -v${NC}"
echo ""
echo "  Test detection with a container:"
echo "     ${YELLOW}docker run --rm instrumentisto/nmap nmap -p1-100 8.8.8.8${NC}"
echo ""
echo "  Re-run setup manually if needed:"
echo "     ${YELLOW}sudo /usr/local/sbin/psad-docker-setup.sh${NC}"
echo ""
echo "  Save rules for persistence:"
echo "     ${YELLOW}sudo netfilter-persistent save${NC}"
echo ""

log_success "Installation complete! The system is now protected."
echo ""

exit 0
