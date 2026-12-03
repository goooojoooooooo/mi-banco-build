#!/usr/bin/env bash
# Comprobaciones automaticas del codigo (se ejecuta desde la raiz del repo, en Linux).
# Uso: bash tools/check_gates.sh [--self-test]
set -euo pipefail

FALLOS=0
AVISOS=0

APP_DIRS=(App Core/Sources NotificationExt Widgets Shared)
HIGIENE_RUTAS=(App Core NotificationExt Widgets Shared UITests project.yml tools .github)

fallo() { # mensaje, lineas...
  local msg="$1"; shift
  echo "FALLO: $msg"
  printf '  %s\n' "$@"
  FALLOS=$((FALLOS + 1))
}

aviso() { # mensaje, lineas...
  local msg="$1"; shift
  echo "AVISO: $msg"
  printf '  %s\n' "$@"
  AVISOS=$((AVISOS + 1))
}

# Rutas existentes de una lista (relativas a $PWD).
existentes() {
  local d
  for d in "$@"; do if [ -e "$d" ]; then printf '%s\n' "$d"; fi; done
  return 0
}

# a) Registros prohibidos en codigo de la app.
check_registros() {
  local dirs=() d res
  while IFS= read -r d; do dirs+=("$d"); done < <(existentes "${APP_DIRS[@]}")
  [ ${#dirs[@]} -gt 0 ] || return 0
  res=$(grep -rnIE --include='*.swift' \
    '(^|[^A-Za-z0-9_.])(print|debugPrint|dump|NSLog|os_log|Logger)\(' "${dirs[@]}" \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
  if [ -n "$res" ]; then
    mapfile -t l <<<"$res"
    fallo "Registros prohibidos (print/debugPrint/dump/NSLog/os_log/Logger) en codigo de la app; no se puede registrar nada" "${l[@]}"
  fi
}

# b) Fines de linea: ningun fichero versionado con CRLF en el indice.
check_crlf() {
  local todos
  # safe.directory: en el contenedor de CI el repo pertenece a otro usuario.
  local eol
  eol=$(git -c safe.directory="$PWD" ls-files --eol) || { fallo "No se pudo ejecutar git ls-files --eol" "(¿no es un repositorio git?)"; return 0; }
  todos=$(grep -E '^i/crlf' <<<"$eol" | cut -f2 || true)
  if [ -n "$todos" ]; then
    mapfile -t l <<<"$todos"
    fallo "Ficheros versionados con fin de linea CRLF en el indice (deben ser LF)" "${l[@]}"
  fi
}

# c) Portapapeles: UIPasteboard solo en App/MoveMoney/Pasteboard.swift.
check_portapapeles() {
  [ -d App ] || return 0
  local res
  if [ -f App/MoveMoney/Pasteboard.swift ]; then
    res=$(grep -rnI --include='*.swift' 'UIPasteboard' App \
      | grep -v '^App/MoveMoney/Pasteboard\.swift:' || true)
  else
    res=$(grep -rnI --include='*.swift' 'UIPasteboard' App || true)
  fi
  if [ -n "$res" ]; then
    mapfile -t l <<<"$res"
    fallo "UIPasteboard solo puede usarse en App/MoveMoney/Pasteboard.swift" "${l[@]}"
  fi
}

# d) CI: sin runners macos-15-intel.
check_intel() {
  [ -d .github/workflows ] || return 0
  local res
  res=$(grep -nE 'runs-on:[[:space:]]*["'"'"']?macos-15-intel|default:[[:space:]]*"macos-15-intel"' \
    .github/workflows/*.yml /dev/null | cut -d: -f1,2 || true)
  if [ -n "$res" ]; then
    mapfile -t l <<<"$res"
    fallo "Flujos de CI que usan macos-15-intel (prohibido; usar el runner de Namespace)" "${l[@]}"
  fi
}

# e) Higiene del repositorio publico: sin rutas de Windows ni correos.
check_higiene() {
  local dirs=() d res
  while IFS= read -r d; do dirs+=("$d"); done < <(existentes "${HIGIENE_RUTAS[@]}")
  [ ${#dirs[@]} -gt 0 ] || return 0
  # Seguridad pro (C-12): también la forma de Git Bash (/c/Users/...) y cualquier letra de unidad.
  res=$(grep -rnIE --exclude=check_gates.sh '[A-Za-z]:\\Users|[A-Za-z]:/Users|(^|[^A-Za-z0-9_.])/[a-z]/Users/' "${dirs[@]}" \
    | sed -E 's/^([^:]+:[0-9]+):.*/\1 (ruta de Windows)/' || true)
  if [ -n "$res" ]; then
    mapfile -t l <<<"$res"
    fallo "Rutas de Windows en el repositorio publico" "${l[@]}"
  fi
  res=$(grep -rnIoE --exclude=check_gates.sh \
    '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}' "${dirs[@]}" \
    | grep -vE '@users\.noreply\.github\.com$|@(example\.com|example\.org)$' \
    | grep -vE '@[0-9]+x\.(png|jpg|jpeg|webp|pdf|svg|heic)$' \
    | sed -E 's/^([^:]+:[0-9]+):.*/\1 (direccion de correo)/' || true)
  if [ -n "$res" ]; then
    mapfile -t l <<<"$res"
    fallo "Direcciones de correo en el repositorio publico (solo noreply de GitHub y example.com/org)" "${l[@]}"
  fi
}

# f) DemoMode solo dentro de #if DEBUG (salvo en App/DemoMode.swift).
# st[n]: 1 = rama activa es DEBUG, 0 = rama que no es DEBUG, 2 = "#if !DEBUG" (su #else es DEBUG).
AWK_DEMOMODE='
  function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
  {
    t = trim($0)
    if (t ~ /^#if([ \t]|$)/) {
      n++
      if (t ~ /^#if[ \t]+DEBUG$/) st[n] = 1
      else if (t ~ /^#if[ \t]+!DEBUG$/) st[n] = 2
      else st[n] = 0
    } else if (t ~ /^#(else|elseif)([ \t]|$)/) {
      if (n > 0) {
        if (st[n] == 1) st[n] = 0
        else if (st[n] == 2 && t ~ /^#else/) st[n] = 1
      }
    } else if (t ~ /^#endif/) {
      if (n > 0) n--
    }
    if (t ~ /^\/\//) next
    if ($0 ~ /DemoMode/) {
      dentro = 0
      for (i = 1; i <= n; i++) if (st[i] == 1) dentro = 1
      if (!dentro) print FILENAME ":" FNR
    }
  }'

check_demomode() {
  [ -d App ] || return 0
  local f res="" r
  while IFS= read -r f; do
    [ "$f" = "App/DemoMode.swift" ] && continue
    grep -qI 'DemoMode' "$f" || continue
    r=$(awk "$AWK_DEMOMODE" "$f")
    if [ -n "$r" ]; then res+="$r"$'\n'; fi
  done < <(find App -name '*.swift' | LC_ALL=C sort)
  if [ -n "$res" ]; then
    mapfile -t l <<<"${res%$'\n'}"
    fallo "DemoMode mencionado fuera de un bloque #if DEBUG ... #endif" "${l[@]}"
  fi
  if [ -f App/DemoMode.swift ]; then
    local primera
    primera=$(grep -m1 -E '^[[:space:]]*#' App/DemoMode.swift | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' || true)
    if [ "$primera" != "#if DEBUG" ]; then
      fallo "App/DemoMode.swift debe empezar (primera directiva) por #if DEBUG" "App/DemoMode.swift:1"
    fi
  fi
}

# g) Nombre visible: el de Core (appDisplayName, «Onyx»). Ni «Mi Banco» en el codigo de la app ni en la pagina de vuelta
#    del banco; ninguna cadena con "mibanco" salvo los identificadores que NO cambian (lista cerrada: argumentos de
#    lanzamiento, ids com.mibanco..., grupo compartido, esquema, etiqueta y nombres de fichero de la copia, preferencias
#    de la demo, la direccion de vuelta registrada en Enable Banking); y CFBundleDisplayName de project.yml igual al nombre de Core.
NOMBRE_FUENTE=Core/Sources/MiBancoCore/AppName.swift
NOMBRE_IDENTIFICADORES='^[^:]+:[0-9]+:"(-MiBanco[A-Za-z]*|com\.mibanco\.[A-Za-z.]+|group\.com\.mibanco\.shared|mibanco|MiBanco|MiBanco-[^"]*|MiBancoDemoPreferences|https://goooojoooooooo\.github\.io/mi-banco-build/cb/)"$'

check_nombre() {
  local dirs=() d res nombre
  while IFS= read -r d; do dirs+=("$d"); done < <(existentes "${APP_DIRS[@]}" Redirect)
  if [ ${#dirs[@]} -gt 0 ]; then
    res=$(grep -rnIi 'mi banco' "${dirs[@]}" | cut -d: -f1,2 || true)
    if [ -n "$res" ]; then
      mapfile -t l <<<"$res"
      fallo "El nombre viejo «Mi Banco» en el codigo de la app (el nombre visible es appDisplayName de Core)" "${l[@]}"
    fi
    res=$(grep -rnIoiE --include='*.swift' '"[^"]*mi-?banco[^"]*"' "${dirs[@]}" \
      | grep -vE "$NOMBRE_IDENTIFICADORES" | cut -d: -f1,2 || true)
    if [ -n "$res" ]; then
      mapfile -t l <<<"$res"
      fallo "Cadenas con \"MiBanco\"/\"mibanco\" que no son identificadores conocidos (el nombre visible es appDisplayName)" "${l[@]}"
    fi
  fi
  [ -f project.yml ] || return 0
  nombre=""
  if [ -f "$NOMBRE_FUENTE" ]; then
    nombre=$(sed -nE 's/^public let appDisplayName = "([^"]+)"[[:space:]]*$/\1/p' "$NOMBRE_FUENTE")
  fi
  if [ -z "$nombre" ]; then
    fallo "No se pudo leer appDisplayName de $NOMBRE_FUENTE" "$NOMBRE_FUENTE"
    return 0
  fi
  res=$(grep -nE '^[[:space:]]*CFBundleDisplayName:' project.yml \
    | grep -vE "^[0-9]+:[[:space:]]*CFBundleDisplayName:[[:space:]]*\"?${nombre}\"?[[:space:]]*$" \
    | sed -E 's/^([0-9]+):.*/project.yml:\1/' || true)
  if [ -n "$res" ]; then
    mapfile -t l <<<"$res"
    fallo "CFBundleDisplayName distinto de appDisplayName (\"$nombre\")" "${l[@]}"
  fi
  if ! grep -qE '^[[:space:]]*CFBundleDisplayName:' project.yml; then
    fallo "project.yml no declara CFBundleDisplayName" "project.yml"
  fi
}

# h) Manifiestos de privacidad (SEC-01): deben existir en la app y en las dos extensiones, declarados en project.yml.
PRIVACY_MANIFESTS=(
  App/PrivacyInfo.xcprivacy
  NotificationExt/PrivacyInfo.xcprivacy
  Widgets/PrivacyInfo.xcprivacy
)

check_privacy_manifests() {
  [ -f project.yml ] || return 0
  local m faltan=() sin_declarar=() incompletos=() key
  for m in "${PRIVACY_MANIFESTS[@]}"; do
    if [ ! -s "$m" ]; then
      faltan+=("$m")
      continue
    fi
    if ! grep -qF "$m" project.yml; then
      sin_declarar+=("$m")
    fi
    for key in NSPrivacyTracking NSPrivacyTrackingDomains NSPrivacyCollectedDataTypes NSPrivacyAccessedAPITypes; do
      if ! grep -qF "<key>${key}</key>" "$m"; then
        incompletos+=("$m (falta $key)")
      fi
    done
  done
  if [ ${#faltan[@]} -gt 0 ]; then
    fallo "Falta PrivacyInfo.xcprivacy en uno o mas targets" "${faltan[@]}"
  fi
  if [ ${#sin_declarar[@]} -gt 0 ]; then
    fallo "PrivacyInfo.xcprivacy no declarado en project.yml" "${sin_declarar[@]}"
  fi
  if [ ${#incompletos[@]} -gt 0 ]; then
    fallo "PrivacyInfo.xcprivacy sin claves obligatorias" "${incompletos[@]}"
  fi
}


# k) Aviso ampliado (Pantallas): nunca una plataforma vacia. En la extension de avisos, el hueco inicial es minimo
#    (InitialContentSizeRatio <= 0.05), el texto del aviso lo pone el sistema (DefaultContentHidden: false) y la
#    extension no depende del grupo de apps (sin application-groups ni ALTAppGroups): todo viaja en el aviso.
check_aviso_ampliado() {
  [ -f project.yml ] || return 0
  local bloque ratio oculto
  bloque=$(awk '/^  MiBancoNotification:/{d=1; print; next} d && /^  [A-Za-z]/{exit} d{print}' project.yml)
  [ -n "$bloque" ] || return 0
  ratio=$(grep -E 'UNNotificationExtensionInitialContentSizeRatio:' <<<"$bloque" | sed -E 's/.*: *//' | tr -d '[:space:]' || true)
  if [ -z "$ratio" ] || ! awk -v r="$ratio" 'BEGIN { exit !(r + 0 <= 0.05) }'; then
    fallo "Aviso ampliado: UNNotificationExtensionInitialContentSizeRatio debe ser <= 0.05 (hay: ${ratio:-nada})" "project.yml (MiBancoNotification)"
  fi
  oculto=$(grep -E 'UNNotificationExtensionDefaultContentHidden:' <<<"$bloque" | sed -E 's/.*: *//' | tr -d '[:space:]' || true)
  if [ "$oculto" != "false" ]; then
    fallo "Aviso ampliado: UNNotificationExtensionDefaultContentHidden debe ser false (hay: ${oculto:-nada})" "project.yml (MiBancoNotification)"
  fi
  if grep -qE 'application-groups|ALTAppGroups' <<<"$bloque"; then
    fallo "Aviso ampliado: la extension de avisos no debe usar el grupo de apps" "project.yml (MiBancoNotification)"
  fi
}

# l) Seguridad pro (C-2): ninguna acción que apunta en el libro (llama a `IngestRunner`) se publica con frase de Siri
#    (con el iPhone bloqueado cualquiera podría apuntar un pago falso por voz), y cada una fija su `authenticationPolicy`
#    a conciencia. Siguen siendo acciones de Atajos para las automatizaciones.
check_frases_siri() {
  [ -d App ] || return 0
  local f decl name n res=() sin=()
  while IFS= read -r f; do
    grep -q 'IngestRunner\.' "$f" || continue
    while IFS=: read -r n decl; do
      name=$(sed -E 's/^[[:space:]]*struct[[:space:]]+([A-Za-z0-9_]+).*/\1/' <<<"$decl")
      if ! grep -qE 'static[[:space:]]+(let|var)[[:space:]]+authenticationPolicy' "$f"; then
        sin+=("$f:$n (sin authenticationPolicy: decide si corre con el iPhone bloqueado)")
      fi
      while IFS= read -r hit; do
        [ -n "$hit" ] && res+=("$(cut -d: -f1,2 <<<"$hit") (frase de Siri en $name, que apunta en el libro)")
      done < <(grep -rnE --include='*.swift' "AppShortcut\\([[:space:]]*intent:[[:space:]]*${name}\\(" App || true)
    done < <(grep -nE '^[[:space:]]*struct[[:space:]]+[A-Za-z0-9_]+[[:space:]]*:[^{]*AppIntent' "$f" || true)
  done < <(grep -rlI --include='*.swift' 'AppIntent' App | LC_ALL=C sort)
  if [ ${#res[@]} -gt 0 ]; then
    fallo "Acciones que apuntan en el libro publicadas con frase de Siri (por voz con el iPhone bloqueado)" "${res[@]}"
  fi
  if [ ${#sin[@]} -gt 0 ]; then
    fallo "Acciones que apuntan en el libro sin authenticationPolicy explícita" "${sin[@]}"
  fi
}

# m) Seguridad pro (C-12): el repositorio de compilación es público. Ni una cabecera de clave privada, ni un IBAN con
#    dígitos de control válidos que no sea uno de los ejemplos públicos que ya usan las pruebas. Se imprime el fichero y
#    la línea, nunca lo encontrado. (Las rutas de la carpeta del usuario las mira `check_higiene`.)
IBAN_LONGITUDES='AD24 AE23 AL28 AT20 AZ28 BA20 BE16 BG22 BH22 BI27 BR29 BY28 CH21 CR22 CY28 CZ24 DE22 DJ27 DK18 DO28 EE20 EG29 ES24 FI18 FO18 FR27 GB22 GE22 GI23 GL18 GR27 GT28 HN28 HR21 HU28 IE22 IL23 IQ23 IS26 IT27 JO30 KW30 KZ20 LB28 LC32 LI21 LT20 LU20 LV21 LY25 MC27 MD24 ME22 MK19 MR27 MT31 MU30 NL18 NO15 PK24 PL28 PS29 PT25 QA29 RO24 RS22 SA24 SC31 SD18 SE24 SI19 SK24 SM27 ST25 SV28 TL23 TN24 TR26 UA29 VA22 VG24 XK20'
# Los ejemplos publicos (ISO 13616 y documentacion de bancos) que ya usan las pruebas y la demo.
IBAN_EJEMPLOS_PUBLICOS=(DE89370400440532013000 ES7921000813610123456789 ES9121000418450200051332 FR7630006000011234567890189 GB82WEST12345698765432 IE29AIBK93115212345678 IL620108000000099999999 LT121000011101001000 TL380080012345678910157)

check_secretos() {
  local dirs=() d res
  while IFS= read -r d; do dirs+=("$d"); done < <(existentes "${HIGIENE_RUTAS[@]}" Redirect)
  [ ${#dirs[@]} -gt 0 ] || return 0
  res=$(grep -rnIE --exclude=check_gates.sh -e '-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY-----' "${dirs[@]}" \
    | cut -d: -f1,2 | sed -E 's/$/ (cabecera de clave privada)/' || true)
  if [ -n "$res" ]; then
    mapfile -t l <<<"$res"
    fallo "Cabecera de clave privada en el repositorio publico" "${l[@]}"
  fi
  # Ronda 1 (I-2): un archivo de clave se reconoce por su nombre aunque sea binario (.p12) o no lleve cabecera.
  res=$(find "${dirs[@]}" -type f \( -iname '*.pem' -o -iname '*.p8' -o -iname '*.p12' -o -iname '*.pfx' -o -iname '*.key' \) \
    | LC_ALL=C sort | sed -E 's/$/ (archivo de clave)/' || true)
  if [ -n "$res" ]; then
    mapfile -t l <<<"$res"
    fallo "Archivo de clave en el repositorio publico" "${l[@]}"
  fi
  res=$(grep -rnIoE --exclude=check_gates.sh '\b[A-Z]{2}[0-9]{2}( ?[0-9A-Z]{4}){2,7}( ?[0-9A-Z]{1,3})?\b' "${dirs[@]}" \
    | awk -v longitudes="$IBAN_LONGITUDES" -v ejemplos="${IBAN_EJEMPLOS_PUBLICOS[*]}" '
      BEGIN {
        n = split(longitudes, a, " "); for (i = 1; i <= n; i++) largo[substr(a[i], 1, 2)] = substr(a[i], 3) + 0
        n = split(ejemplos, b, " "); for (i = 1; i <= n; i++) publico[b[i]] = 1
      }
      {
        # fichero:linea:texto (el texto es lo ultimo; los nombres de fichero del repo no llevan «:»)
        k = index($0, ":"); f = substr($0, 1, k - 1); rest = substr($0, k + 1)
        k = index(rest, ":"); ln = substr(rest, 1, k - 1); s = substr(rest, k + 1)
        gsub(/ /, "", s)
        pais = substr(s, 1, 2); control = substr(s, 3, 2)
        if (!(pais in largo) || length(s) != largo[pais]) next
        if (control == "00" || control == "01" || control == "99") next
        if (s in publico) next
        t = substr(s, 5) substr(s, 1, 4); r = 0
        for (i = 1; i <= length(t); i++) {
          ch = substr(t, i, 1)
          if (ch ~ /[0-9]/) r = (r * 10 + ch) % 97
          else r = (r * 100 + index("ABCDEFGHIJKLMNOPQRSTUVWXYZ", ch) + 9) % 97
        }
        if (r == 1) print f ":" ln " (IBAN con digitos de control validos que no es un ejemplo publico)"
      }' | LC_ALL=C sort -u || true)
  if [ -n "$res" ]; then
    mapfile -t l <<<"$res"
    fallo "IBAN que parece real en el repositorio publico" "${l[@]}"
  fi
}

# n) Seguridad pro (C-12): cada artefacto que suben los flujos dura 3 dias como mucho (`retention-days`), porque el
#    repositorio es publico y cualquiera con cuenta de GitHub puede bajarlos mientras duran.
check_retencion() {
  [ -d .github/workflows ] || return 0
  local res
  res=$(awk '
    function cerrar() {
      if (inicio) { if (dias == "" || dias + 0 > 3) print fichero ":" inicio " (retention-days: falta o pasa de 3)"; inicio = 0; dias = "" }
    }
    FNR == 1 { cerrar(); fichero = FILENAME }
    /^[[:space:]]*$/ { next }
    {
      match($0, /^[[:space:]]*/); sangria = RLENGTH
      if (inicio && sangria <= paso) cerrar()
      if ($0 ~ /^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*actions\/upload-artifact/) {
        cerrar(); inicio = FNR; dias = ""
        paso = ($0 ~ /^[[:space:]]*-/) ? sangria : sangria - 2
        next
      }
      if (inicio && $0 ~ /retention-days:/) { d = $0; sub(/.*retention-days:[[:space:]]*/, "", d); sub(/[^0-9].*/, "", d); dias = d }
    }
    END { cerrar() }' .github/workflows/*.yml)
  if [ -n "$res" ]; then
    mapfile -t l <<<"$res"
    fallo "Artefactos de CI sin retention-days de 3 dias como mucho (el repositorio es publico)" "${l[@]}"
  fi
}

resumen() {
  if [ "$FALLOS" -eq 0 ]; then
    echo "Comprobaciones: OK"
    if [ "$AVISOS" -gt 0 ]; then echo "(avisos: $AVISOS)"; fi
    return 0
  fi
  echo "Comprobaciones: $FALLOS fallo(s)"
  return 1
}

ejecutar_todo() {
  check_registros
  check_crlf
  check_portapapeles
  check_intel
  check_higiene
  check_demomode
  check_nombre
  check_privacy_manifests
  check_aviso_ampliado
  check_frases_siri
  check_secretos
  check_retencion
}

# Un IBAN con los dígitos de control correctos para un país y una cuenta dados (lo usa el autotest para inventar su
# trampa en el momento: este fichero no lleva ningún IBAN válido que no sea un ejemplo público).
iban_con_control() { # pais, cuenta
  awk -v p="$1" -v c="$2" 'BEGIN {
    s = c p "00"; r = 0
    for (i = 1; i <= length(s); i++) {
      ch = substr(s, i, 1)
      if (ch ~ /[0-9]/) { r = (r * 10 + ch) % 97 } else { v = index("ABCDEFGHIJKLMNOPQRSTUVWXYZ", ch) + 9; r = (r * 100 + v) % 97 }
    }
    printf "%s%02d%s\n", p, 98 - r, c
  }'
}

# --self-test: cada regla debe detectar su caso en un directorio temporal fuera del repo.
self_test() {
  local script tmp ok=0 bad=0 o
  script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "cd /; rm -rf '$tmp'" EXIT
  esperar() { # nombre, salida, patron, [1=debe aparecer | 0=no debe aparecer]
    local quiere="${4:-1}" hay=0
    if grep -qE "$3" <<<"$2"; then hay=1; fi
    if [ "$hay" = "$quiere" ]; then echo "  ok: $1"; ok=$((ok+1)); else echo "  MAL: $1"; bad=$((bad+1)); fi
  }
  correr() { (cd "$tmp" && bash "$script" 2>&1) || true; }

  cd "$tmp"
  git init -q .
  mkdir -p App/MoveMoney App/Views Core/Sources .github/workflows
  printf 'let a = 1\nprint("x")\n// print("ok")\nNSLog("y")\nlet l = Logger(subsystem: "a")\n' > App/Log.swift
  printf 'import UIKit\nUIPasteboard.general.string = "x"\n' > App/Views/Clip.swift
  printf 'jobs:\n  a:\n    runs-on: macos-15-intel\n' > .github/workflows/mala.yml
  printf 'default: "macos-15-intel"\n' > .github/workflows/mala2.yml
  printf 'let p = "C:\\Users\\alguien"\nlet q = "C:/Users/otro"\n// yo@gmail.com\nlet r = "/c/Users/otro/x"\n' > Core/Sources/Ruta.swift
  # Seguridad pro (C-2): un intent que apunta en el libro, con frase de Siri y sin authenticationPolicy; otro que no
  # apunta nada puede tener frase.
  mkdir -p App/Intents
  printf 'struct ApuntaIntent: AppIntent {\n    func perform() async throws -> some IntentResult {\n        try await IngestRunner.run(x)\n    }\n}\n' > App/Intents/Apunta.swift
  printf 'struct LeeIntent: AppIntent {\n    func perform() async throws -> some IntentResult { .result() }\n}\n' > App/Intents/Lee.swift
  printf 'AppShortcut(intent: ApuntaIntent(), phrases: ["Apunta en \\(.applicationName)"])\nAppShortcut(intent: LeeIntent(), phrases: ["Lee \\(.applicationName)"])\n' > App/Intents/Atajos.swift
  # Seguridad pro (C-12): cabecera de clave privada (partida aquí para que este fichero no la lleve), un IBAN con
  # dígitos de control válidos inventado aquí mismo, el ejemplo público, uno con el control mal y uno con espacios.
  printf 'texto\n%s%s\n' '-----BEGIN RSA PRIV' 'ATE KEY-----' > Core/Sources/Clave.txt
  iban_trampa=$(iban_con_control ES 00000000000000000000)
  iban_trampa_esp=$(iban_con_control ES 00000000000000000001 | sed -E 's/(.{4})/\1 /g; s/ $//')
  printf 'let a = "%s"\nlet b = "ES9121000418450200051332"\nlet c = "ES9221000418450200051332"\nlet d = "%s"\n' \
    "$iban_trampa" "$iban_trampa_esp" > App/Ib.swift
  printf 'jobs:\n  a:\n    steps:\n      - uses: actions/upload-artifact@abc # v4\n        with:\n          name: x\n          path: y\n      - uses: actions/upload-artifact@abc # v4\n        with:\n          name: z\n          retention-days: 30\n          path: w\n' > .github/workflows/subida.yml
  printf 'let x = DemoMode.on\n#if DEBUG\nlet y = DemoMode.on\n#else\nlet z = DemoMode.on\n#endif\n#if DEBUG\n#if os(iOS)\nlet w = DemoMode.on\n#endif\nlet v = DemoMode.on\n#endif\n' > App/Views/Demo.swift
  printf 'import Foundation\n#if os(iOS)\n#endif\n' > App/DemoMode.swift
  printf 'a\r\nb\r\n' > crlf.txt
  mkdir -p Core/Sources/MiBancoCore Redirect
  printf 'public let appDisplayName = "Onyx"\n' > Core/Sources/MiBancoCore/AppName.swift
  printf 'Text("Mi Banco")\nlet k = "com.mibanco.banking"\nlet x = "Abre MiBanco ya"\nlet a = ["-MiBancoDemoToday", "group.com.mibanco.shared"]\nlet f = "MiBanco-%s.json"\n// en mibanco://cb\n' '\\(dia)' > App/Views/Nombre.swift
  printf '<title>Mi Banco</title>\n' > Redirect/index.html
  printf 'targets:\n  A:\n    info:\n      properties:\n        CFBundleDisplayName: Onyx\n        CFBundleDisplayName: Mi Banco\n  MiBancoNotification:\n    info:\n      properties:\n        ALTAppGroups: [g]\n        NSExtension:\n          NSExtensionAttributes:\n            UNNotificationExtensionDefaultContentHidden: true\n            UNNotificationExtensionInitialContentSizeRatio: 0.6\n' > project.yml
  git -c core.autocrlf=false -c core.safecrlf=false add -A >/dev/null 2>&1
  o=$(correr)
  esperar "registros: print" "$o" 'App/Log\.swift:2:'
  esperar "registros: NSLog" "$o" 'App/Log\.swift:4:'
  esperar "registros: Logger" "$o" 'App/Log\.swift:5:'
  esperar "registros: comentario ignorado" "$o" 'App/Log\.swift:3$' 0
  esperar "crlf" "$o" 'crlf\.txt'
  esperar "portapapeles (sin Pasteboard.swift)" "$o" 'App/Views/Clip\.swift:2:'
  esperar "intel runs-on" "$o" 'mala\.yml:3$'
  esperar "intel default" "$o" 'mala2\.yml:1$'
  esperar "ruta Windows con barra invertida" "$o" 'Ruta\.swift:1 '
  esperar "ruta Windows con barra normal" "$o" 'Ruta\.swift:2 '
  esperar "correo" "$o" 'Ruta\.swift:3 '
  esperar "DemoMode fuera de DEBUG" "$o" 'App/Views/Demo\.swift:1$'
  esperar "DemoMode en #else de DEBUG" "$o" 'App/Views/Demo\.swift:5$'
  esperar "DemoMode en DEBUG permitido (3)" "$o" 'App/Views/Demo\.swift:3$' 0
  esperar "DemoMode anidado en DEBUG permitido (9)" "$o" 'App/Views/Demo\.swift:9$' 0
  esperar "DemoMode tras #endif anidado permitido (11)" "$o" 'App/Views/Demo\.swift:11$' 0
  esperar "DemoMode.swift sin #if DEBUG primero" "$o" 'App/DemoMode\.swift:1$'
  esperar "nombre viejo en una vista" "$o" 'App/Views/Nombre\.swift:1$'
  esperar "nombre viejo en la pagina de vuelta" "$o" 'Redirect/index\.html:1$'
  esperar "cadena MiBanco que no es identificador" "$o" 'App/Views/Nombre\.swift:3$'
  esperar "identificador com.mibanco permitido" "$o" 'App/Views/Nombre\.swift:2$' 0
  esperar "argumento y grupo permitidos" "$o" 'App/Views/Nombre\.swift:4$' 0
  esperar "nombre de fichero de copia permitido" "$o" 'App/Views/Nombre\.swift:5$' 0
  esperar "comentario con el esquema permitido" "$o" 'App/Views/Nombre\.swift:6$' 0
  esperar "CFBundleDisplayName viejo" "$o" '^  project\.yml:6$'
  esperar "CFBundleDisplayName igual al de Core permitido" "$o" '^  project\.yml:5$' 0
  esperar "manifiesto ausente en App" "$o" 'App/PrivacyInfo\.xcprivacy$'
  esperar "manifiesto ausente en NotificationExt" "$o" 'NotificationExt/PrivacyInfo\.xcprivacy$'
  esperar "manifiesto ausente en Widgets" "$o" 'Widgets/PrivacyInfo\.xcprivacy$'
  esperar "aviso ampliado: hueco inicial grande" "$o" 'InitialContentSizeRatio debe ser <= 0.05 \(hay: 0.6\)'
  esperar "aviso ampliado: texto del sistema oculto" "$o" 'DefaultContentHidden debe ser false \(hay: true\)'
  esperar "aviso ampliado: grupo de apps en la extension" "$o" 'extension de avisos no debe usar el grupo de apps'
  esperar "ruta de la carpeta del usuario (forma /c/Users)" "$o" 'Ruta\.swift:4 '
  esperar "frase de Siri en un intent que apunta en el libro" "$o" 'App/Intents/Atajos\.swift:1 \(frase de Siri'
  esperar "frase de Siri en un intent que no apunta (permitida)" "$o" 'App/Intents/Atajos\.swift:2 ' 0
  esperar "intent que apunta sin authenticationPolicy" "$o" 'App/Intents/Apunta\.swift:1 \(sin authenticationPolicy'
  esperar "intent que no apunta no necesita authenticationPolicy" "$o" 'App/Intents/Lee\.swift' 0
  esperar "cabecera de clave privada" "$o" 'Core/Sources/Clave\.txt:2 \(cabecera de clave privada\)'
  esperar "la cabecera no se imprime" "$o" 'PRIVATE|PRIV' 0
  esperar "IBAN con control valido" "$o" 'App/Ib\.swift:1 \(IBAN'
  esperar "IBAN con espacios" "$o" 'App/Ib\.swift:4 \(IBAN'
  esperar "IBAN de ejemplo publico permitido" "$o" 'App/Ib\.swift:2 ' 0
  esperar "IBAN con el control mal no cuenta" "$o" 'App/Ib\.swift:3 ' 0
  esperar "el IBAN no se imprime" "$o" "${iban_trampa:0:8}" 0
  esperar "subida sin retention-days" "$o" 'subida\.yml:4 \(retention-days'
  esperar "subida con retention-days de mas" "$o" 'subida\.yml:8 \(retention-days'
  esperar "resumen con fallos" "$o" 'Comprobaciones: [0-9]+ fallo'

  printf 'UIPasteboard.general\n' > App/MoveMoney/Pasteboard.swift
  mkdir -p NotificationExt Widgets
  printf '<plist><dict><key>NSPrivacyTracking</key><false/></dict></plist>\n' > App/PrivacyInfo.xcprivacy
  o=$(correr)
  esperar "portapapeles permitido en Pasteboard.swift" "$o" 'Pasteboard\.swift:1:' 0
  esperar "portapapeles prohibido fuera de Pasteboard.swift" "$o" 'Clip\.swift:2:'
  esperar "manifiesto incompleto detectado" "$o" 'App/PrivacyInfo\.xcprivacy \(falta NSPrivacyAccessedAPITypes\)'

  # Caso limpio: sin falsos positivos.
  rm -r App Core .github Redirect crlf.txt project.yml NotificationExt Widgets
  mkdir -p App NotificationExt Widgets Core/Sources/MiBancoCore .github/workflows
  printf 'public let appDisplayName = "Onyx"\n' > Core/Sources/MiBancoCore/AppName.swift
  printf 'let k = "com.mibanco.banking"\nlet s = "mibanco"\nlet t = AppIdentity.displayName\n' > App/Ids.swift
  printf 'targets:\n  A:\n    sources:\n      - path: App/PrivacyInfo.xcprivacy\n      - path: NotificationExt/PrivacyInfo.xcprivacy\n      - path: Widgets/PrivacyInfo.xcprivacy\n    info:\n      properties:\n        CFBundleDisplayName: Onyx\n  MiBancoNotification:\n    info:\n      properties:\n        NSExtension:\n          NSExtensionAttributes:\n            UNNotificationExtensionDefaultContentHidden: false\n            UNNotificationExtensionInitialContentSizeRatio: 0.01\n' > project.yml
  for m in App/PrivacyInfo.xcprivacy NotificationExt/PrivacyInfo.xcprivacy Widgets/PrivacyInfo.xcprivacy; do
    printf '<plist><dict><key>NSPrivacyTracking</key><false/><key>NSPrivacyTrackingDomains</key><array/><key>NSPrivacyCollectedDataTypes</key><array/><key>NSPrivacyAccessedAPITypes</key><array/></dict></plist>\n' > "$m"
  done
  printf '#if DEBUG\nenum DemoMode {}\n#endif\n' > App/DemoMode.swift
  printf '#if DEBUG\nlet a = DemoMode.on\n#endif\nlet i = "icon@2x.png"\nlet c = "a@example.com b@users.noreply.github.com"\nlet r = footprint(3)\n' > App/Ok.swift
  printf 'runs-on: namespace-profile-onyx\n# NO usar macos-15-intel\n' > .github/workflows/ok.yml
  printf 'jobs:\n  a:\n    steps:\n      - uses: actions/upload-artifact@abc # v4\n        with:\n          name: x\n          retention-days: 3\n          path: y\n' > .github/workflows/subida.yml
  mkdir -p App/Intents
  printf 'struct ApuntaIntent: AppIntent {\n    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed\n    func perform() async throws -> some IntentResult {\n        try await IngestRunner.run(x)\n    }\n}\n' > App/Intents/Apunta.swift
  printf 'let b = "ES9121000418450200051332"\n' > App/Ib.swift
  git -c core.autocrlf=false add -A >/dev/null 2>&1
  o=$(correr)
  esperar "limpio: OK" "$o" '^Comprobaciones: OK'
  if ! grep -qE '^Comprobaciones: OK' <<<"$o"; then echo "$o"; fi

  # Seguridad pro, ronda 1 (I-2): sync_build.sh pasa la puerta sobre lo que va a publicar (después de copiarlo y antes
  # del commit) y, si falla, no hace commit ni push. Todo en local: un remoto desnudo en el directorio temporal.
  local sync_script pub iban_falso caso
  sync_script="$(dirname "$script")/sync_build.sh"
  pub="$tmp/publicar"
  preparar_publicacion() { # deja src (con su commit limpio), remoto.git y dst (clonado en la rama main)
    cd /
    if [ -d "$pub" ]; then rm -r "$pub"; fi
    mkdir -p "$pub/src/tools" "$pub/src/App"
    cp "$script" "$pub/src/tools/check_gates.sh"
    cp "$sync_script" "$pub/src/tools/sync_build.sh"
    printf 'let a = 1\n' > "$pub/src/App/Ok.swift"
    git -C "$pub/src" init -q -b main
    git -C "$pub/src" -c core.autocrlf=false add -A
    git -C "$pub/src" -c user.name=prueba -c user.email=prueba@example.com commit -qm limpio
    git init -q --bare -b main "$pub/remoto.git"
    git clone -q "$pub/remoto.git" "$pub/dst" 2>/dev/null
    git -C "$pub/dst" config user.name prueba
    git -C "$pub/dst" config user.email prueba@example.com
    git -C "$pub/dst" commit -q --allow-empty -m inicio
    git -C "$pub/dst" push -q origin main 2>/dev/null
  }
  plantar() { # ruta relativa, contenido: lo apunta en src y hace commit (lo que llegaria a HEAD por descuido)
    mkdir -p "$(dirname "$pub/src/$1")"
    printf '%s\n' "$2" > "$pub/src/$1"
    git -C "$pub/src" -c core.autocrlf=false add -A
    git -C "$pub/src" -c user.name=prueba -c user.email=prueba@example.com commit -qm trampa
  }
  publicar() { (cd "$pub/src" && BUILD_DIR="$pub/dst" BUILD_BRANCH=main bash tools/sync_build.sh 2>&1; echo "salida=$?"); }
  rechaza() { # nombre, valor que nunca debe salir impreso
    local antes_dst antes_remoto o2
    antes_dst=$(git -C "$pub/dst" rev-parse HEAD)
    antes_remoto=$(git -C "$pub/remoto.git" rev-parse main)
    o2=$(publicar)
    esperar "publicar $1: se niega" "$o2" '^salida=[1-9]'
    esperar "publicar $1: dice por que" "$o2" 'No se publica'
    esperar "publicar $1: sin commit" "$(git -C "$pub/dst" rev-parse HEAD)" "^$antes_dst\$"
    esperar "publicar $1: sin push" "$(git -C "$pub/remoto.git" rev-parse main)" "^$antes_remoto\$"
    esperar "publicar $1: la copia no se queda a medias" "$(git -C "$pub/dst" status --porcelain)" '.' 0
    if [ -n "$2" ]; then esperar "publicar $1: el valor no se imprime" "$o2" "$2" 0; fi
  }

  preparar_publicacion
  o=$(publicar)
  esperar "publicar limpio: publica" "$o" '^salida=0'
  esperar "publicar limpio: llega al remoto" "$(git -C "$pub/remoto.git" log -1 --format=%s main)" '^sync '

  preparar_publicacion
  plantar App/Clave.txt "$(printf '%s%s' '-----BEGIN PRIV' 'ATE KEY-----')"
  rechaza "cabecera de clave privada" 'BEGIN'

  preparar_publicacion
  iban_falso=$(iban_con_control ES 21000418450200051399)
  plantar App/Iban.swift "let i = \"$iban_falso\""
  rechaza "IBAN con control valido" "$iban_falso"

  preparar_publicacion
  plantar App/Ruta.swift 'let r = "/c/Users/alguien/Downloads"'
  rechaza "ruta de la carpeta del usuario" 'alguien'

  for caso in pem p8 p12 key; do
    preparar_publicacion
    plantar "App/clave.$caso" 'contenido'
    rechaza "archivo de clave .$caso" ''
  done
  cd "$tmp"

  echo "Self-test: $ok correctos, $bad fallidos"
  [ "$bad" -eq 0 ]
}

main() {
  if [ "${1:-}" = "--self-test" ]; then
    self_test
    exit $?
  fi
  # Ronda 1 (I-2): lo que llama `sync_build.sh` desde la copia que va a publicar, después de copiarla y antes del commit:
  # solo las reglas de fugas (rutas y correos, secretos, artefactos). Imprime archivo:línea y el tipo, nunca el valor.
  if [ "${1:-}" = "--antes-de-publicar" ]; then
    check_higiene
    check_secretos
    check_retencion
    resumen
    exit $?
  fi
  if [ ! -e .git ]; then echo "Ejecutar desde la raiz del repo"; exit 2; fi
  ejecutar_todo
  resumen
}

main "$@"
