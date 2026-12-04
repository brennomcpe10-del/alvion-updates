#!/usr/bin/env bash
# Executar somente no computador de desenvolvimento, sem sudo.
set -euo pipefail
umask 077
if [ "$(id -u)" -eq 0 ]; then echo "Execute sem sudo." >&2; exit 1; fi
for cmd in gpg dpkg-deb python3; do command -v "$cmd" >/dev/null || { echo "Falta: $cmd"; exit 1; }; done
export GNUPGHOME="$HOME/.local/share/alvion-signing"
install -d -m 700 "$GNUPGHOME"
export GPG_TTY="$(tty)"
UIDKEY="Alvion OS Archive Signing"
FPR=$(gpg --batch --with-colons --list-secret-keys "$UIDKEY" 2>/dev/null | awk -F: '$1=="fpr" && !found {print $10; found=1}' || true)
if [ -z "$FPR" ]; then
  echo "Crie uma senha forte para a chave de assinatura."
  gpg --quick-generate-key "$UIDKEY" rsa3072 sign 2y
  FPR=$(gpg --batch --with-colons --list-secret-keys "$UIDKEY" | awk -F: '$1=="fpr" && !found {print $10; found=1}')
fi
[ "${#FPR}" -eq 40 ]
OUT=$(mktemp -d "$HOME/Alvion-publicacao-XXXXXX")
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
mkdir -p "$OUT/apt/pool"
for VERSION in 1.0.0 1.0.1; do
  PKG="$WORK/$VERSION"
  mkdir -p "$PKG/DEBIAN" "$PKG/usr/share/alvion-os"
  cat > "$PKG/DEBIAN/control" <<EOF
Package: alvion-release
Version: $VERSION
Architecture: all
Maintainer: Alvion OS
Section: misc
Priority: optional
Description: Identificador de versao do Alvion OS
 Pacote inicial para validar atualizacoes assinadas do Alvion OS.
EOF
  printf '%s\n' "$VERSION" > "$PKG/usr/share/alvion-os/update-version"
  chmod -R a+rX "$PKG"
  dpkg-deb --root-owner-group --build "$PKG" "$OUT/apt/pool/alvion-release_${VERSION}_all.deb"
done
python3 - "$OUT/apt" <<'PY'
from pathlib import Path
import sys, subprocess, hashlib, gzip
from datetime import datetime, timezone, timedelta
from email.utils import format_datetime
root=Path(sys.argv[1])
entries=[]
for p in sorted((root/'pool').glob('*.deb')):
    b=p.read_bytes()
    c=subprocess.check_output(['dpkg-deb','-f',str(p)],text=True).rstrip()
    entries.append(c+'\nFilename: '+p.relative_to(root).as_posix()+'\nSize: '+str(len(b))+'\nSHA256: '+hashlib.sha256(b).hexdigest()+'\nSHA512: '+hashlib.sha512(b).hexdigest()+'\n')
data=('\n'.join(entries)+'\n').encode()
(root/'Packages').write_bytes(data)
(root/'Packages.gz').write_bytes(gzip.compress(data,mtime=0))
now=datetime.now(timezone.utc)
release=['Origin: Alvion OS','Label: Alvion OS','Architectures: amd64 all','Description: Atualizacoes assinadas do Alvion OS','Date: '+format_datetime(now,usegmt=True),'Valid-Until: '+format_datetime(now+timedelta(days=180),usegmt=True)]
for algo in ('SHA256','SHA512'):
    release.append(algo+':')
    for name in ('Packages','Packages.gz'):
        b=(root/name).read_bytes()
        release.append(' '+hashlib.new(algo.lower(),b).hexdigest()+' '+str(len(b))+' '+name)
(root/'Release').write_text('\n'.join(release)+'\n')
PY
gpg --local-user "$FPR" --digest-algo SHA256 --clearsign --output "$OUT/apt/InRelease" "$OUT/apt/Release"
gpg --local-user "$FPR" --digest-algo SHA256 --detach-sign --output "$OUT/apt/Release.gpg" "$OUT/apt/Release"
gpg --export-options export-minimal --export "$FPR" > "$OUT/apt/archive-keyring.gpg"
gpgv --keyring "$OUT/apt/archive-keyring.gpg" "$OUT/apt/InRelease"
chmod -R a+rX "$OUT/apt"
echo "PUBLICAR APENAS A PASTA apt DE: $OUT"
echo "FINGERPRINT: $FPR"
echo "Chave PRIVADA: $GNUPGHOME (nunca publicar; manter backup seguro separado)."
