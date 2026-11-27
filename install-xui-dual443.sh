#!/usr/bin/env bash
# Fresh Debian/Ubuntu systemd installation. Run from the directory for xui.log.
set -Eeuo pipefail
umask 022

usage() {
    cat <<'HELP'
用法：sudo bash install-xui-dual443.sh [--domain 站点域名] [--panel-domain 面板域名]
       [--region US|JP|HK|DE|TW|SG] [--sg-lang en|zh-Hant] [--email ACME邮箱] [--panel-port 端口]
首次无参数运行时交互选择。面板默认共用站点域名，首次安装随机生成空闲高位 TCP 端口和用户名。
使用 --domain 自动安装时默认 US 英文，新加坡默认英文。重跑时自动读取已保存的配置。
支持 Debian 12/13、Ubuntu 22.04/24.04 的 systemd 主机。请把所用域名 A/AAAA 直接解析到主机。
放行 TCP 80、TCP/UDP 443，并为自己的管理地址放行脚本显示的面板 TCP 端口。
在私有目录运行。xui.log 包含面板密码、API Token 和两个可导入的客户端链接。
可用 --region 或 --sg-lang 切换脚本管理的首页。已有独立 3x-ui 实例需要单独规划迁移。
HELP
}

die() { printf '错误：%s\n' "$*" >&2; exit 1; }
step() { printf '\n%s\n' "$*"; }

domain='' panel_domain='' panel_port='' region='' sg_lang=''
email=''
while (($#)); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --domain|--panel-domain|--panel-port|--region|--sg-lang|--email)
            (($# >= 2)) && [[ -n "$2" && "$2" != --* ]] || die "$1 缺少参数"
            case "$1" in
                --domain) domain=$2 ;;
                --panel-domain) panel_domain=$2 ;;
                --panel-port) panel_port=$2 ;;
                --region) region=$2 ;;
                --sg-lang) sg_lang=$2 ;;
                --email) email=$2 ;;
            esac
            shift 2 ;;
        *) die "未知参数 $1（用 --help 查看用法）" ;;
    esac
done
export LC_ALL=C
normalize_domain() {
    local value=${1,,} label='[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?'
    value=${value%.}
    [[ ${#value} -le 253 && $value =~ ^($label\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$ ]] ||
        die '请输入完整域名，例如 node.example.com（不含协议、端口或路径）'
    printf '%s' "$value"
}
validate_port() {
    [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( $1 >= 1024 && $1 <= 65535 )) ||
        die '面板端口须在 1024–65535 之间'
    case "$1" in 2096|8443|10443) die '面板端口与订阅服务或内部监听冲突' ;; esac
}
[[ -z $panel_port ]] || validate_port "$panel_port"
[[ $EUID == 0 ]] || die '请用 sudo bash 或以 root 运行'
[[ -f /etc/os-release && -d /run/systemd/system ]] || die '需要运行 systemd 的 Linux 主机'
. /etc/os-release
case "$ID:$VERSION_ID" in debian:12|debian:13|ubuntu:22.04|ubuntu:24.04) ;; *) die "暂未适配 $ID $VERSION_ID" ;; esac

release=v3.11.0
installer_sha=9684bae4f769b2127fcceceb4f200045657381311867529e6ba76c6b58e2825d
state=/var/lib/xui-dual443
panel=/usr/local/x-ui/x-ui
result=/etc/x-ui/install-result.env
log=$PWD/xui.log
marker='# Managed by install-xui-dual443.sh'
site_root=/var/www/xui-dual443
export DEBIAN_FRONTEND=noninteractive
exec 9>/run/lock/xui-dual443.lock
flock -n 9 || die '另一份安装脚本正在运行'
work=$(mktemp -d)
log_tmp=''
cleanup() {
    [[ -z "$log_tmp" ]] || rm -f -- "$log_tmp"
    rm -rf -- "$work"
}
trap cleanup EXIT
trap 'printf "失败（第 %s 行）。排除原因后用相同参数重跑。\n" "$LINENO" >&2' ERR

saved_domain='' saved_port='' saved_panel='' saved_region='' saved_lang=''
if [[ -f $state/instance ]]; then
    # The first release stored just the site name and panel port.
    read -r saved_domain saved_port saved_panel extra < "$state/instance"
    [[ -n $saved_domain && -n $saved_port && -z $extra ]] || die '实例记录不完整'
    saved_panel=${saved_panel:-$saved_domain}
    validate_port "$saved_port"
fi
if [[ -f $state/locale ]]; then
    read -r saved_region saved_lang < "$state/locale"
fi
if [[ -z $domain && -z $saved_domain ]]; then
    [[ -t 0 ]] || die '首次非交互运行请传入 --domain'
    read -rp '请输入解析到本机的站点域名：' domain
    [[ -n $panel_domain ]] || read -rp '面板域名（回车共用站点域名）：' panel_domain
    [[ -n $region ]] || read -rp '首页地区 US / JP / HK / DE / TW / SG [US]：' region
    if [[ ${region^^} == SG && -z $sg_lang ]]; then
        read -rp '新加坡首页语言 en / zh-Hant [en]：' sg_lang
    fi
fi
domain=$(normalize_domain "${domain:-$saved_domain}")
panel_domain=$(normalize_domain "${panel_domain:-${saved_panel:-$domain}}")
if [[ -n $saved_domain ]]; then
    panel_port=${panel_port:-$saved_port}
    [[ $domain == "$saved_domain" && $panel_domain == "$saved_panel" && $panel_port == "$saved_port" ]] ||
        die "已安装实例的域名或面板端口与参数不符；请核对 $state/instance"
fi
region=${region:-${saved_region:-US}}
region=${region^^}
case "$region" in US|JP|HK|DE|TW|SG) ;; *) die '地区可选 US / JP / HK / DE / TW / SG' ;; esac
if [[ $region == SG ]]; then
    if [[ -z $sg_lang && $saved_region == SG ]]; then sg_lang=$saved_lang; fi
    case "${sg_lang,,}" in ''|en) sg_lang=en ;; zh-hant) sg_lang=zh-Hant ;; *) die '新加坡语言可选 en / zh-Hant' ;; esac
else
    [[ -z $sg_lang ]] || die '--sg-lang 仅适用于 SG'
    sg_lang=-
fi
hosts=("$domain")
[[ $panel_domain == "$domain" ]] || hosts+=("$panel_domain")
cert_dir=/etc/letsencrypt/live/$domain
cert=$cert_dir/fullchain.pem
key=$cert_dir/privkey.pem

preflight_log() {
    [[ ! -L "$log" ]] || die '当前目录的 xui.log 是符号链接'
    if [[ -e "$log" ]]; then
        [[ -f "$log" ]] && grep -Fxq -- "$marker $domain:$panel_port" "$log" && [[ -f $state/instance ]] ||
            die '当前目录已有其他 xui.log，请从另一个私有目录运行'
    fi
    log_tmp=$(mktemp -- "$PWD/.xui.log.XXXXXXXX")
}

write_log() {
    local status=$1
    [[ -n "$log_tmp" ]] || log_tmp=$(mktemp -- "$PWD/.xui.log.XXXXXXXX")
    {
        printf 'Username:    %s\nPassword:    %s\n' "$XUI_USERNAME" "$XUI_PASSWORD"
        printf 'Port:        %s\nWebBasePath: %s\n' "$panel_port" "$base"
        printf 'Database:    SQLite (/etc/x-ui/x-ui.db)\nAccess URL:  https://%s:%s/%s/\n' "$panel_domain" "$panel_port" "$base"
        printf 'API Token:   %s\nStatus:      %s\n' "$XUI_API_TOKEN" "$status"
        if [[ -f $work/links ]]; then printf '\n'; cat "$work/links"; fi
        printf '\n%s %s:%s\n' "$marker" "$domain" "$panel_port"
    } > "$log_tmp"
    chmod 600 "$log_tmp"
    mv -fT -- "$log_tmp" "$log"
    log_tmp=''
}

for hostname in "${hosts[@]}"; do
    getent ahosts "$hostname" >/dev/null || die "$hostname 在这台主机上无法解析"
done
if ! command -v ss >/dev/null || ! command -v curl >/dev/null || ! command -v openssl >/dev/null; then
    apt-get update -qq
    apt-get install -y --no-install-recommends curl openssl ca-certificates iproute2
fi
if [[ -z $panel_port ]]; then
    shuf -i 49152-65535 > "$work/ports"
    while read -r candidate; do
        sockets=$(ss -H -tan "sport = :$candidate")
        if [[ -z $sockets ]]; then panel_port=$candidate; break; fi
    done < "$work/ports"
    [[ -n $panel_port ]] || die '没有找到空闲的高位 TCP 端口'
fi
preflight_log
if [[ -z $saved_domain ]]; then
    for existing in /etc/x-ui/x-ui.db /etc/default/x-ui /usr/local/x-ui /usr/bin/x-ui \
        /etc/systemd/system/x-ui.service /etc/systemd/system/x-ui.service.d "$result" \
        "/etc/letsencrypt/renewal/$domain.conf" "$cert_dir" "$site_root" \
        /etc/nginx/conf.d/xui-dual443-{http,origin}.conf \
        /etc/nginx/modules-enabled/99-xui-dual443-stream.conf \
        /etc/letsencrypt/renewal-hooks/deploy/60-xui-dual443; do
        [[ ! -e "$existing" && ! -L "$existing" ]] || die "安装前发现已有配置 $existing，请先核对归属"
    done
    for p in 443 8443 10443 2096 "$panel_port"; do
        [[ -z $(ss -H -ltn "sport = :$p") ]] || die "TCP $p 正在使用"
    done
    [[ -z $(ss -H -lun 'sport = :443') ]] || die 'UDP 443 正在使用'
    http_listeners=$(ss -H -ltnp 'sport = :80')
    if [[ -n $http_listeners ]] && grep -Fv '"nginx"' <<<"$http_listeners" >/dev/null; then
        die 'TCP 80 正由其他服务监听，HTTP-01 验证需要这个端口'
    fi
    if command -v nginx >/dev/null; then
        nginx -T > "$work/nginx.current" 2>/dev/null || die '现有 Nginx 配置校验失败'
        if grep -Eq '^[[:space:]]*stream[[:space:]]*\{' "$work/nginx.current" ||
           awk -v site="$domain" -v panel="$panel_domain" '$1=="server_name" {for(i=2;i<=NF;i++){gsub(/;/,"",$i); if($i==site || $i==panel) found=1}} END{exit !found}' "$work/nginx.current"; then
            die '现有 Nginx 已有 stream 配置或同域名站点，请先处理冲突'
        fi
    fi
    install -d -m 700 "$state"
    printf '%s %s %s\n' "$domain" "$panel_port" "$panel_domain" > "$state/instance.new"
    mv -T "$state/instance.new" "$state/instance"
fi
printf '%s %s\n' "$region" "$sg_lang" > "$state/locale.new"
mv -T "$state/locale.new" "$state/locale"
printf '面板入口 %s:%s（TCP）；站点 %s（TCP 443）。\n' "$panel_domain" "$panel_port" "$domain"

# Leave the service gated across reboots until a real certificate is configured.
gate=/etc/systemd/system/x-ui.service.d/40-dual443-tls.conf
install -d -m 755 "$(dirname "$gate")"
printf '%s\n[Unit]\nConditionPathExists=%s/tls-ready\n' "$marker" "$state" > "$work/gate"
if ! cmp -s "$work/gate" "$gate"; then
    [[ ! -e $gate ]] || die "已有其他服务配置 $gate"
    install -m 644 "$work/gate" "$gate"
    systemctl daemon-reload
fi
if [[ ! -x $panel || ! -f /etc/systemd/system/x-ui.service || ! -s /etc/x-ui/x-ui.db ]]; then
    step "1/4 安装官方 3x-ui $release（SQLite）"
    curl -fsSL --retry 3 --connect-timeout 15 \
        "https://raw.githubusercontent.com/MHSanaei/3x-ui/$release/install.sh" -o "$work/install.sh"
    printf '%s  %s\n' "$installer_sha" "$work/install.sh" | sha256sum --check --status ||
        die '3x-ui 安装器 SHA-256 校验失败'
    # Keep the initial credentials so an interrupted installation can reuse them.
    if [[ ! -f $state/initial.env ]]; then
        initial_user=$(openssl rand -hex 6)
        initial_pass=$(openssl rand -hex 18)
        initial_base=$(openssl rand -hex 12)
        {
            printf 'XUI_USERNAME=%s\n' "$initial_user"
            printf 'XUI_PASSWORD=%s\n' "$initial_pass"
            printf 'XUI_WEB_BASE_PATH=%s\n' "$initial_base"
        } > "$work/initial.env"
        install -m 600 "$work/initial.env" "$state/initial.env.new"
        mv -T "$state/initial.env.new" "$state/initial.env"
    fi
    . "$state/initial.env"
    install -m 600 /dev/null "$state/installer.log"
    # The upstream installer chooses its own working directory.
    (cd "$work" && env -i PATH="$PATH" HOME=/root LC_ALL=C DEBIAN_FRONTEND=noninteractive \
        XUI_NONINTERACTIVE=1 XUI_DB_TYPE=sqlite XUI_SSL_MODE=none \
        XUI_ENABLE_FAIL2BAN=false XUI_PANEL_PORT="$panel_port" XUI_USERNAME="$XUI_USERNAME" \
        XUI_PASSWORD="$XUI_PASSWORD" XUI_WEB_BASE_PATH="$XUI_WEB_BASE_PATH" \
        bash ./install.sh "$release") > "$state/installer.log" 2>&1 ||
        die "官方安装器失败，详情在 $state/installer.log"
fi
[[ -x $panel && -f /etc/systemd/system/x-ui.service && -s /etc/x-ui/x-ui.db ]] ||
    die "官方安装未生成完整服务，详见 $state/installer.log"
valid_result() (
    unset XUI_USERNAME XUI_PASSWORD XUI_API_TOKEN XUI_PANEL_PORT XUI_WEB_BASE_PATH XUI_DB_TYPE
    [[ -s $result && -O $result && ! -L $result && $(stat -c %a "$result") == 600 ]] || return 1
    bash -n "$result" && . "$result" || return 1
    [[ ${XUI_DB_TYPE:-} == sqlite && ${XUI_PANEL_PORT:-} == "$panel_port" &&
       ${XUI_WEB_BASE_PATH:-} =~ ^/?[[:alnum:]]+/?$ &&
       -n ${XUI_USERNAME:-} && -n ${XUI_PASSWORD:-} && -n ${XUI_API_TOKEN:-} ]]
)
if ! valid_result; then
    [[ ! -e $state/tls-ready && -s $state/initial.env ]] ||
        die '安装凭据缺失或不完整，请核对 /etc/x-ui/install-result.env'
    # Recover only an interrupted first install, before exposing the panel.
    . "$state/initial.env"
    "$panel" setting -username "$XUI_USERNAME" -password "$XUI_PASSWORD" \
        -port "$panel_port" -webBasePath "$XUI_WEB_BASE_PATH" > "$work/restore"
    new_token=$("$panel" setting -getApiToken -tokenName dual443-bootstrap -tokenScope admin |
        awk '$1=="apiToken:" {print $2}')
    [[ -n $new_token ]] || die '无法恢复面板安装凭据'
    {
        printf 'XUI_USERNAME=%q\nXUI_PASSWORD=%q\n' "$XUI_USERNAME" "$XUI_PASSWORD"
        printf 'XUI_PANEL_PORT=%q\nXUI_WEB_BASE_PATH=%q\n' "$panel_port" "$XUI_WEB_BASE_PATH"
        printf 'XUI_ACCESS_URL=%q\nXUI_API_TOKEN=%q\nXUI_DB_TYPE=sqlite\n' \
            "https://$panel_domain:$panel_port/$XUI_WEB_BASE_PATH/" "$new_token"
    } > "$work/result"
    install -m 600 "$work/result" "$result.new"
    mv -T "$result.new" "$result"
    valid_result || die '恢复后的面板凭据校验失败'
fi
. "$result"
base=${XUI_WEB_BASE_PATH#/}
base=${base%/}
[[ $XUI_DB_TYPE == sqlite && $XUI_PANEL_PORT == "$panel_port" && $base =~ ^[[:alnum:]]+$ &&
   -n $XUI_USERNAME && -n $XUI_PASSWORD && -n $XUI_API_TOKEN ]] ||
    die '3x-ui 安装结果缺少所需的实际凭据或与参数不符'
[[ -f "$log" ]] || write_log '等待证书及节点验证'

step '2/4 安装 Nginx，配置 HTTP-01 和证书续期'
apt-get update -qq
apt-get install -y --no-install-recommends nginx libnginx-mod-stream certbot python3 openssl
install -d -m 755 "$site_root" "$site_root/.well-known" "$site_root/.well-known/acme-challenge"
# Usage: write_regional_page REGION LANGUAGE OUTPUT
# LANGUAGE selects en or zh for SG. Use "-" for the regional default.
write_regional_page() {
  python3 - "$@" <<'PYTHON_REGIONAL_PAGE'
import sys
from html import escape
from pathlib import Path
from string import Template

# Language, page heading, lead city, IANA zone, comparison heading, city list, fallback.
pages = {
    "US": (
        "en-US", "United States clocks", "New York", "America/New_York", "Across the country",
        [("Chicago", "America/Chicago"), ("Denver", "America/Denver"), ("Los Angeles", "America/Los_Angeles")],
        "Enable JavaScript to see the current time.",
    ),
    "JP": (
        "ja-JP", "東京の時刻", "東京", "Asia/Tokyo", "世界の都市",
        [("ソウル", "Asia/Seoul"), ("ロンドン", "Europe/London"), ("ニューヨーク", "America/New_York")],
        "現在時刻を表示するには、JavaScript を有効にしてください。",
    ),
    "HK": (
        "zh-HK", "香港時鐘", "香港", "Asia/Hong_Kong", "世界各地時間",
        [("新加坡", "Asia/Singapore"), ("倫敦", "Europe/London"), ("溫哥華", "America/Vancouver")],
        "請啟用 JavaScript 以顯示目前時間。",
    ),
    "DE": (
        "de-DE", "Berliner Ortszeit", "Berlin", "Europe/Berlin", "Weitere Ortszeiten",
        [("Lissabon", "Europe/Lisbon"), ("Warschau", "Europe/Warsaw"), ("Tokio", "Asia/Tokyo")],
        "Aktivieren Sie JavaScript, um die aktuelle Uhrzeit zu sehen.",
    ),
    "TW": (
        "zh-TW", "臺北時鐘", "臺北", "Asia/Taipei", "其他城市時間",
        [("東京", "Asia/Tokyo"), ("雪梨", "Australia/Sydney"), ("舊金山", "America/Los_Angeles")],
        "請啟用 JavaScript 以顯示目前時間。",
    ),
    "SG": (
        "en-SG", "Singapore time", "Singapore", "Asia/Singapore", "Around the region",
        [("Bangkok", "Asia/Bangkok"), ("Jakarta", "Asia/Jakarta"), ("Tokyo", "Asia/Tokyo")],
        "Enable JavaScript to see the current time.",
    ),
    "SG-ZH": (
        "zh-Hant-SG", "新加坡時間", "新加坡", "Asia/Singapore", "區內城市時間",
        [("曼谷", "Asia/Bangkok"), ("雅加達", "Asia/Jakarta"), ("東京", "Asia/Tokyo")],
        "請啟用 JavaScript 以顯示目前時間。",
    ),
}

if len(sys.argv) != 4:
    sys.exit("usage: write_regional_page REGION LANGUAGE OUTPUT")
region, language, output = sys.argv[1:]
region = region.upper()
if region not in ("US", "JP", "HK", "DE", "TW", "SG"):
    sys.exit("unsupported region: " + region)
language = language.lower().replace("_", "-")
variant = region
if region == "SG":
    if language in ("zh", "zh-sg", "zh-hant", "zh-hant-sg"):
        variant = "SG-ZH"
    elif language not in ("", "-", "en", "en-sg"):
        sys.exit("unsupported Singapore language: " + language)

lang, title, lead, lead_zone, compare, cities, fallback = pages[variant]
rows = "".join(
    '<li><span>{}</span><time data-zone="{}">—</time></li>'.format(escape(city), escape(zone))
    for city, zone in cities
)
page = Template("""<!doctype html>
<html lang="$lang"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light"><title>$title</title>
<style>
*{box-sizing:border-box}
body{--paper:#f5f1e9;--ink:#172e45;--accent:#a73d24;--band:repeating-linear-gradient(90deg,var(--accent) 0 17px,transparent 17px 23px);
  margin:0;color:var(--ink);background:var(--paper);font-family:system-ui,"PingFang TC","Microsoft JhengHei",sans-serif}
body.JP{--paper:#f8f6ef;--ink:#262a2a;--accent:#9f363b;--band:radial-gradient(circle at 8px 50%,var(--accent) 0 4px,transparent 4.5px) 0 0/19px 100%}
body.HK{--paper:#f0f5ee;--ink:#103c38;--accent:#126953;--band:repeating-linear-gradient(125deg,var(--accent) 0 2px,transparent 2px 9px)}
body.DE{--paper:#f7f2cc;--ink:#24241f;--accent:#564b0a;--band:repeating-linear-gradient(90deg,var(--ink) 0 4px,transparent 4px 8px)}
body.TW{--paper:#fbf1e8;--ink:#352a40;--accent:#804434;--band:repeating-linear-gradient(45deg,var(--accent) 0 3px,transparent 3px 10px)}
body.SG{--paper:#eef3fa;--ink:#192e49;--accent:#345d91;--band:repeating-linear-gradient(90deg,var(--accent) 0 27px,transparent 27px 31px,var(--accent) 31px 34px,transparent 34px 39px)}
main{max-width:60rem;margin:auto;padding:clamp(2rem,8vw,6rem) clamp(1.2rem,5vw,4rem)}
header{border-bottom:2px solid var(--ink);padding-bottom:1.1rem}
header::before{content:"";display:block;width:6rem;height:.65rem;background:var(--band);margin-bottom:1.4rem}
h1,h2,p{margin:0}h1{font-size:clamp(1.6rem,4vw,2.8rem);line-height:1.2}
.clock{padding:clamp(1.8rem,5vw,3.5rem) 0}.place,h2{font-size:1rem;font-weight:650;color:var(--accent)}
time{font-variant-numeric:tabular-nums}.clock time{display:block;font-size:clamp(2.8rem,10vw,7.5rem);font-weight:600;letter-spacing:-.055em;line-height:1.12}
.date{font-size:clamp(1rem,2.5vw,1.35rem);min-height:1.6em;margin-top:.55rem}
.JP h1,.TW h1{font-family:"Yu Mincho","Songti TC","PMingLiU",serif}
ul{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:1.25rem;list-style:none;margin:.75rem 0 0;padding:0}
li{border-top:1px solid var(--ink);padding:.75rem 0;display:grid;gap:.25rem}
li time{font-weight:650;font-size:clamp(1.15rem,3vw,2rem)}
@media(max-width:34rem){ul{grid-template-columns:1fr;gap:0}li{display:flex;align-items:center;justify-content:space-between}}
</style></head><body class="$region"><main>
<header><h1>$title</h1></header>
<section class="clock" aria-labelledby="place"><h2 class="place" id="place">$lead</h2>
<time id="lead" data-zone="$lead_zone">—</time><p class="date" id="date"></p></section>
<section aria-labelledby="compare"><h2 id="compare">$compare</h2><ul>$rows</ul></section>
<noscript><p>$fallback</p></noscript></main>
<script>
(() => {
  const locale = document.documentElement.lang;
  const primary = document.getElementById('lead');
  const date = document.getElementById('date');
  const dateFormat = new Intl.DateTimeFormat(locale, {
    timeZone: primary.dataset.zone, weekday: 'long', year: 'numeric', month: 'long', day: 'numeric'
  });
  const clocks = Array.from(document.querySelectorAll('[data-zone]'), element => {
    const options = {timeZone: element.dataset.zone, hour: 'numeric', minute: '2-digit'};
    if (element === primary) options.second = '2-digit';
    return [element, new Intl.DateTimeFormat(locale, options)];
  });
  function tick() {
    const now = new Date();
    for (const [element, format] of clocks) {
      element.textContent = format.format(now);
      element.dateTime = now.toISOString();
    }
    date.textContent = dateFormat.format(now);
    window.setTimeout(tick, 1000 - now.getMilliseconds());
  }
  tick();
})();
</script></body></html>
""").substitute(lang=escape(lang), region=region, title=escape(title), lead=escape(lead),
                lead_zone=escape(lead_zone), compare=escape(compare), rows=rows, fallback=escape(fallback))

Path(output).write_text(page, encoding="utf-8")
PYTHON_REGIONAL_PAGE
}

write_regional_page "$region" "$sg_lang" "$work/index.html"
index_file=$site_root/index.html
legacy_index='<!doctype html><html lang="en"><meta charset="utf-8"><title>Welcome</title><h1>Welcome</h1></html>'
if [[ -L $index_file || ( -e $index_file && ! -f $index_file ) ]]; then
    die "首页路径不是普通文件：$index_file"
fi
matches_index_record() {
    [[ -s $1 ]] && (cd "$site_root" && sha256sum --check --status "$1")
}
if [[ -f $index_file ]] && matches_index_record "$state/index.pending"; then
    mv -T "$state/index.pending" "$state/index.sha256"
fi
if [[ ! -e $index_file ]] || cmp -s "$work/index.html" "$index_file" ||
   matches_index_record "$state/index.sha256" ||
   cmp -s "$index_file" <(printf '%s\n' "$legacy_index"); then
    # Keep both checksums valid across an interrupted page replacement.
    (cd "$work" && sha256sum index.html) > "$state/index.sha256.new"
    mv -T "$state/index.sha256.new" "$state/index.pending"
    if ! cmp -s "$work/index.html" "$index_file"; then
        staged_index=$(mktemp "$site_root/.index.XXXXXXXX")
        install -m 644 "$work/index.html" "$staged_index"
        mv -fT "$staged_index" "$index_file"
    fi
    mv -T "$state/index.pending" "$state/index.sha256"
else
    printf '检测到自定义首页，已保留 %s。\n' "$index_file"
fi
http6='' tcp6=''
if [[ -r /proc/net/if_inet6 ]] && grep -q . /proc/net/if_inet6; then
    http6='listen [::]:80;'
    tcp6='listen [::]:443;'
fi
cat > "$work/http.conf" <<EOF
$marker
server {
    listen 80;
    $http6
    server_name ${hosts[*]};
    root $site_root;
    location ^~ /.well-known/acme-challenge/ { default_type text/plain; try_files \$uri =404; }
    location / { return 301 https://$domain\$request_uri; }
}
EOF

# Validate each distribution include before reloading. Restore its previous file on failure.
apply_nginx() {
    local source=$1 dest=$2 previous=$work/previous changed=0
    if [[ -e "$dest" || -L "$dest" ]]; then
        [[ -f "$dest" && ! -L "$dest" && $(head -n1 "$dest") == "$marker" ]] ||
            die "已有其他配置 $dest"
        if cmp -s "$source" "$dest"; then
            nginx -t && systemctl reload-or-restart nginx || die "Nginx 无法重新加载 $dest"
            return
        fi
        cp -p -- "$dest" "$previous"
        changed=1
    fi
    install -m 644 "$source" "$dest.new"
    mv -T -- "$dest.new" "$dest"
    if nginx -t && systemctl reload-or-restart nginx; then return; fi
    if ((changed)); then mv -fT -- "$previous" "$dest"; else rm -f -- "$dest"; fi
    nginx -t && systemctl reload-or-restart nginx
    die "Nginx 加载 $dest 失败，已还原本次配置文件"
}
systemctl enable --now nginx
apply_nginx "$work/http.conf" /etc/nginx/conf.d/xui-dual443-http.conf
challenge_probe=$(mktemp -- "$site_root/.well-known/acme-challenge/dual443-XXXXXXXX")
challenge_value=$(openssl rand -hex 16)
printf '%s' "$challenge_value" > "$challenge_probe"
chmod 644 "$challenge_probe"
cert_domains=()
for hostname in "${hosts[@]}"; do
    if ! returned_value=$(curl --noproxy '*' -fsS --retry 4 --retry-all-errors --retry-delay 1 \
        --resolve "$hostname:80:127.0.0.1" --max-time 5 \
        "http://$hostname/.well-known/acme-challenge/${challenge_probe##*/}") || [[ $returned_value != "$challenge_value" ]]; then
        rm -f -- "$challenge_probe"
        die "$hostname 的本机 HTTP-01 验证文件检查失败"
    fi
    cert_domains+=(-d "$hostname")
done
rm -f -- "$challenge_probe"
email_args=(--register-unsafely-without-email)
if [[ -n "$email" ]]; then email_args=(--email "$email"); fi
certbot certonly --non-interactive --agree-tos "${email_args[@]}" --webroot \
    --webroot-path "$site_root" --cert-name "$domain" "${cert_domains[@]}" --keep-until-expiring
[[ -s $cert && -s $key ]] || die 'Certbot 未生成证书或私钥'
systemctl enable --now certbot.timer

step '3/4 配置本机 HTTPS 站点、TCP 转发及面板 HTTPS'
h2_listen='http2'
h2_directive=''
nginx_version=$(nginx -v 2>&1)
if dpkg --compare-versions "${nginx_version##*/}" ge 1.25.1; then
    h2_listen=''
    h2_directive='http2 on;'
fi
cat > "$work/origin.conf" <<EOF
$marker
server {
    listen 127.0.0.1:8443 ssl $h2_listen;
    $h2_directive
    server_name $domain;
    ssl_certificate $cert;
    ssl_certificate_key $key;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ecdh_curve X25519:prime256v1;
    root $site_root;
    index index.html;
}
EOF
cat > "$work/stream.conf" <<EOF
$marker
stream {
    server {
        listen 443;
        $tcp6
        proxy_pass 127.0.0.1:10443;
        proxy_protocol on;
        proxy_timeout 1h;
    }
}
EOF
apply_nginx "$work/origin.conf" /etc/nginx/conf.d/xui-dual443-origin.conf
apply_nginx "$work/stream.conf" /etc/nginx/modules-enabled/99-xui-dual443-stream.conf
check_site() {
    local port=$1 result
    result=$(curl --noproxy '*' --fail --silent --show-error --http2 --tlsv1.3 \
        --resolve "$domain:$port:127.0.0.1" --retry 4 --retry-all-errors --retry-delay 1 \
        --connect-timeout 3 --max-time 6 -o "$work/page" -w '%{http_code} %{http_version}' \
        "https://$domain:$port/") || return 1
    [[ $result == '200 2' ]] && cmp -s "$work/page" "$site_root/index.html"
}
check_site 8443 || die '本机站点的证书、HTTP/2 或页面验证失败'
if [[ ! -e $state/tls-ready ]]; then
    "$panel" setting -webCert "$cert" -webCertKey "$key" > "$work/set-cert"
    "$panel" setting -getCert > "$work/panel-cert"
    grep -Fxq "cert: $cert" "$work/panel-cert" && grep -Fxq "key: $key" "$work/panel-cert" ||
        die '面板未接受证书设置'
    touch "$state/tls-ready"
fi
systemctl enable --now x-ui
hook=/etc/letsencrypt/renewal-hooks/deploy/60-xui-dual443
cat > "$work/renew" <<EOF
#!/bin/sh
$marker
set -eu
[ "\${RENEWED_LINEAGE:-}" = "$cert_dir" ] || exit 0
nginx -t
systemctl reload nginx
systemctl restart x-ui
EOF
if [[ -e $hook ]] && ! cmp -s "$work/renew" "$hook"; then die "已有其他续期钩子 $hook"; fi
install -D -m 755 "$work/renew" "$hook"

step '4/4 通过面板 API 添加节点并测试两条连接'
export BOOT_DOMAIN="$domain" BOOT_PANEL_DOMAIN="$panel_domain" BOOT_PANEL_PORT="$panel_port" BOOT_BASE_PATH="$base"
export BOOT_TOKEN="$XUI_API_TOKEN" BOOT_CERT="$cert" BOOT_KEY="$key" BOOT_WORK="$work"
python3 - <<'PY_NODES'
import glob
import http.client
import json
import os
import re
import secrets
import socket
import ssl
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path
from urllib.parse import quote, urlencode


NODES = {
    "h3": ("VLESS-XHTTP-H3", "bootstrap-vless-h3", 443, ""),
    "reality": ("VLESS-TCP-REALITY", "bootstrap-vless-reality", 10443, "127.0.0.1"),
}
VISION = "xtls-rprx-vision"


class SetupError(Exception):
    pass


def need(condition, reason):
    if not condition:
        raise SetupError(reason)


def api(method, endpoint, payload=None):
    # Use the public hostname for SNI and certificate verification, and a direct
    # loopback socket for transport. HTTPConnection also sets Host for this name.
    conn = http.client.HTTPSConnection(panel_domain, panel_port, timeout=20,
                                       context=ssl.create_default_context())
    conn._create_connection = lambda addr, timeout, source_address=None: socket.create_connection(
        ("127.0.0.1", panel_port), timeout, source_address)
    try:
        body = json.dumps(payload).encode() if payload is not None else None
        conn.request(method, "/" + base_path + "/panel/api/" + endpoint, body=body,
                     headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"})
        response = conn.getresponse()
        need(response.status == 200, "Panel {} {} returned HTTP {}.".format(method, endpoint, response.status))
        result = json.loads(response.read())
        # Panel errors may echo submitted settings. Keep the diagnostic credential-free.
        need(isinstance(result, dict) and result.get("success") is True,
             "Panel rejected {} {}. Inspect the local x-ui journal.".format(method, endpoint))
        return result.get("obj")
    finally:
        conn.close()


def get_rows():
    for attempt in range(12):
        try:
            rows = api("GET", "inbounds/list") or []
            need(isinstance(rows, list), "Unexpected panel inbound list format.")
            return rows
        except (OSError, http.client.HTTPException) as exc:
            if isinstance(exc, ssl.SSLCertVerificationError) or attempt == 11:
                raise
            time.sleep(1)


def field(row, name):
    value = row.get(name)
    if name in ("settings", "streamSettings", "sniffing") and isinstance(value, str):
        return json.loads(value)
    return value


def fetch_owned(rows):
    managed = {}
    for row in rows:
        for kind, (remark, tag, port, listen) in NODES.items():
            if row.get("remark") != remark:
                need(row.get("tag") != tag and
                     (row.get("nodeId") or row.get("port") != port),
                     "An unmanaged inbound holds the reserved tag or port for " + remark + ".")
                continue
            need(kind not in managed and not row.get("nodeId") and row.get("tag") == tag and
                 row.get("protocol") == "vless" and row.get("port") == port and
                 row.get("listen") == listen and row.get("enable") is True and
                 isinstance(row.get("id"), int) and row["id"] > 0,
                 "Duplicate or inconsistent managed inbound " + remark + ".")
            managed[kind] = row
    return managed


def x25519_pair():
    out = subprocess.run([xray, "x25519"], capture_output=True, text=True, check=True).stdout
    fields = dict(line.split(": ", 1) for line in out.splitlines() if ": " in line)
    private = fields.get("PrivateKey", "")
    public = fields.get("Password (PublicKey)", fields.get("PublicKey", ""))
    need(all(re.fullmatch(r"[A-Za-z0-9_-]{43}", v) for v in (private, public)),
         "Unrecognized Xray x25519 output.")
    return private, public


def credentials(kind, row):
    remark, tag, _, _ = NODES[kind]
    if row is None:
        client = {"id": str(uuid.uuid4()), "email": tag, "subId": secrets.token_hex(12),
                  "enable": True, "flow": VISION if kind == "reality" else ""}
        if kind == "h3":
            return client, ("/" + secrets.token_hex(12),)
        return client, (*x25519_pair(), secrets.token_hex(8))
    settings, stream = field(row, "settings"), field(row, "streamSettings")
    try:
        clients = [entry for entry in settings["clients"] if entry.get("email") == tag]
        need(len(clients) == 1, "Missing or duplicate bootstrap client on " + remark + ".")
        client = clients[0]
        need(settings["decryption"] == "none" and
             client["enable"] is True and client.get("subId") and
             str(uuid.UUID(client["id"])) == client["id"] and
             client.get("flow", "") == (VISION if kind == "reality" else ""),
             "Unexpected clients or client credentials on " + remark + ".")
        if kind == "h3":
            path = stream["xhttpSettings"]["path"]
            need(stream["network"] == "xhttp" and stream["security"] == "tls" and
                 re.fullmatch(r"/[0-9a-f]{24}", path), "Inconsistent XHTTP identity on " + remark + ".")
            return client, (path,)
        security = stream["realitySettings"]
        private, public = security["privateKey"], security["settings"]["publicKey"]
        ids = security["shortIds"]
        need(stream["network"] == "tcp" and stream["security"] == "reality" and
             all(re.fullmatch(r"[A-Za-z0-9_-]{43}", k) for k in (private, public)) and
             len(ids) == 1 and re.fullmatch(r"[0-9a-f]{16}", ids[0]),
             "Inconsistent REALITY identity on " + remark + ".")
        return client, (private, public, ids[0])
    except (AttributeError, IndexError, KeyError, TypeError, ValueError) as exc:
        raise SetupError("Malformed saved settings for " + remark + ".") from exc


def configuration(kind, client, identity):
    remark, tag, port, listen = NODES[kind]
    external = [{"forceTls": "same", "dest": domain, "port": 443, "remark": ""}]
    if kind == "h3":
        stream = {"network": "xhttp", "security": "tls", "externalProxy": external,
                  "xhttpSettings": {"path": identity[0], "mode": "packet-up", "host": domain},
                  "tlsSettings": {"serverName": domain, "alpn": ["h3"], "minVersion": "1.3",
                                  "certificates": [{"useFile": True, "certificateFile": cert,
                                                    "keyFile": key, "oneTimeLoading": False}]}}
    else:
        private, public, short_id = identity
        stream = {"network": "tcp", "security": "reality", "externalProxy": external,
                  "sockopt": {"acceptProxyProtocol": True},
                  "realitySettings": {"show": False, "target": "127.0.0.1:8443", "xver": 0,
                                      "serverNames": [domain], "privateKey": private,
                                      "shortIds": [short_id], "settings": {"publicKey": public,
                                      "fingerprint": "chrome", "serverName": domain, "spiderX": "/"}}}
    return {"remark": remark, "tag": tag, "port": port, "listen": listen, "protocol": "vless",
            "enable": True, "trafficReset": "never", "shareAddrStrategy": "custom", "shareAddr": domain,
            "settings": {"clients": [client], "decryption": "none", "encryption": "none"},
            "sniffing": {"enabled": False, "destOverride": []}, "streamSettings": stream}


def reconcile():
    existing = fetch_owned(get_rows())
    planned = {}
    for kind in NODES:
        planned[kind] = configuration(kind, *credentials(kind, existing.get(kind)))
    changed = False
    for kind, desired in planned.items():
        row = existing.get(kind)
        if row is None:
            api("POST", "inbounds/add", desired)
            changed = True
        elif any(field(row, k) != desired[k] for k in ("streamSettings", "shareAddrStrategy", "shareAddr")):
            # v3.11 owns client records separately. Keep the original settings,
            # timestamps and traffic limits when updating the public transport.
            updated = dict(row, streamSettings=desired["streamSettings"],
                           shareAddrStrategy=desired["shareAddrStrategy"], shareAddr=domain)
            api("POST", "inbounds/update/" + str(row["id"]), updated)
            changed = True
    saved = fetch_owned(get_rows())
    for kind, desired in planned.items():
        need(kind in saved, "Missing managed inbound after panel write.")
        client, identity = credentials(kind, saved[kind])
        need(client["id"] == desired["settings"]["clients"][0]["id"] and
             field(saved[kind], "streamSettings") == desired["streamSettings"] and
             configuration(kind, client, identity)["streamSettings"] == desired["streamSettings"],
             "Panel readback failed for " + NODES[kind][0] + ".")
    return planned, changed


def profile(kind, node):
    client = node["settings"]["clients"][0]
    server = node["streamSettings"]
    query = {"encryption": "none", "security": server["security"], "type": server["network"], "sni": domain}
    stream = {"network": server["network"], "security": server["security"]}
    if kind == "h3":
        http = server["xhttpSettings"]
        stream.update(xhttpSettings=http, tlsSettings={"serverName": domain, "alpn": ["h3"],
                                                       "useSystemCA": True})
        query.update(http, alpn="h3")
    else:
        security = server["realitySettings"]
        public, short_id = security["settings"]["publicKey"], security["shortIds"][0]
        stream["realitySettings"] = {"serverName": domain, "password": public, "shortId": short_id,
                                     "fingerprint": "chrome", "spiderX": "/"}
        query.update(pbk=public, sid=short_id, fp="chrome", flow=VISION, spx="/")
    link = "vless://{}@{}:443?{}#{}".format(client["id"], domain, urlencode(query), quote(NODES[kind][0]))
    outbound = {"protocol": "vless", "settings": {"address": "127.0.0.1", "port": 443,
                "id": client["id"], "encryption": "none", "flow": client.get("flow", "")},
                "streamSettings": stream}
    return link, outbound


def verify(kind, outbound):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    config = {"log": {"loglevel": "warning"}, "inbounds": [{"listen": "127.0.0.1", "port": port,
              "protocol": "socks", "settings": {"auth": "noauth"}}], "outbounds": [outbound]}
    # The private configuration goes over stdin. Keep bearer tokens and both
    # nodes' credentials out of subprocess arguments, output and logs.
    proc = subprocess.Popen([xray, "run", "-format", "json", "-config", "stdin:"],
                            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        proc.stdin.write(json.dumps(config).encode())
        proc.stdin.close()
        for _ in range(40):
            if proc.poll() is not None:
                return False
            try:
                with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                    break
            except OSError:
                time.sleep(0.1)
        else:
            return False
        endpoints = [("https://1.1.1.1/cdn-cgi/trace", b"200"),
                     ("https://www.gstatic.com/generate_204", b"204"),
                     ("https://example.com/", b"200")]
        for url, expected in endpoints:
            result = subprocess.run(["curl", "-q", "--silent", "--output", os.devnull,
                    "--write-out", "%{http_code}", "--max-time", "12", "--connect-timeout", "7",
                    "--noproxy", "", "--proxy", "socks5h://127.0.0.1:" + str(port), url],
                    capture_output=True)
            if proc.poll() is None and result.returncode == 0 and result.stdout == expected:
                return True
        return False
    finally:
        if proc.stdin and not proc.stdin.closed:
            proc.stdin.close()
        if proc.poll() is None:
            proc.terminate()
        try:
            proc.wait(3)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


def main():
    global domain, panel_domain, cert, key, base_path, panel_port, token, xray
    os.umask(0o077)
    domain = os.environ["BOOT_DOMAIN"]
    panel_domain = os.environ["BOOT_PANEL_DOMAIN"]
    cert, key = os.environ["BOOT_CERT"], os.environ["BOOT_KEY"]
    base_path, panel_port = os.environ["BOOT_BASE_PATH"], int(os.environ["BOOT_PANEL_PORT"])
    token = os.environ.pop("BOOT_TOKEN")
    work = Path(os.environ["BOOT_WORK"])
    binaries = [p for p in glob.glob("/usr/local/x-ui/bin/xray-linux-*")
                if os.path.isfile(p) and os.access(p, os.X_OK)]
    need(len(binaries) == 1, "Expected one executable bundled Xray in /usr/local/x-ui/bin.")
    xray = binaries[0]
    nodes, changed = reconcile()
    if changed:
        api("POST", "server/restartXrayService")
    links = []
    for kind, node in nodes.items():
        link, outbound = profile(kind, node)
        for attempt in range(3):
            if verify(kind, outbound):
                links.append(link)
                break
            if attempt == 0 and not changed:
                api("POST", "server/restartXrayService")
                changed = True
            time.sleep(1)
        else:
            raise SetupError(NODES[kind][0] + " could not reach any public HTTPS test endpoint through "
                             "the local Xray client. Check Xray, nginx, certificate trust and outbound HTTPS.")
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=work, delete=False) as output:
        output.write("\n".join(links) + "\n")
    os.replace(output.name, work / "links")


if __name__ == "__main__":
    try:
        main()
    except SetupError as exc:
        sys.exit(str(exc))
    except (OSError, ValueError, http.client.HTTPException, subprocess.SubprocessError) as exc:
        sys.exit("Local panel or Xray operation failed ({}). Check HTTPS trust, port, certificate "
                 "paths and the x-ui journal.".format(type(exc).__name__))
PY_NODES
[[ -s $work/links ]] || die '未收到经过验证的客户端链接'
check_site 443 || die '公网 TCP 443 入口的本机回环测试失败'
write_log '已通过服务器本机的两条代理及 HTTPS 测试'
printf '\n完成。面板信息和两个端口均为 443 的节点链接已写入 %s（0600）。\n' "$log"
