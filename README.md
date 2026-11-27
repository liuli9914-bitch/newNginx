# newNginx

用一个 Bash 脚本在全新服务器上安装 Nginx 和 3x-ui。默认只需一个域名和一张证书。浏览器通过 HTTPS 443 访问 City Atlas 城市导航页，两条 VLESS 节点分别使用 TCP 443（REALITY + Vision）和 UDP 443（XHTTP + HTTP/3）。管理面板使用同一域名下的独立 HTTPS 高位端口。

## 安装前

- 使用启用 systemd 的 Debian 12/13 或 Ubuntu 22.04/24.04，并以 root 运行脚本。安装器使用 3x-ui `v3.11.0` 和 SQLite。已有独立 3x-ui 实例的主机需要单独安排迁移。
- 将站点域名的 A 或 AAAA 记录直接指向服务器，确保每个公布的地址都能从公网访问。若要使用独立面板域名，也为它配置相同的解析。使用提供代理功能的 DNS 服务时，请选「仅 DNS」。
- 在主机防火墙和云安全组放行 TCP 80、TCP 443、UDP 443。TCP 80 用于签发和续期证书。面板另需一个可用 TCP 端口，可仅对管理来源地址放行。

## 安装

进入 root 的私有目录后下载脚本。静态页面和节点配置都包含在这个文件中。

```bash
sudo -i
install -d -m 700 /root/newnginx-install
cd /root/newnginx-install
curl -fL --retry 3 https://raw.githubusercontent.com/liuli9914-bitch/newNginx/main/install-xui-dual443.sh -o install-xui-dual443.sh
```

**单域名交互安装**。运行脚本，输入自己的站点域名，在「面板域名」提示处直接回车，再选择首页地区。

```bash
bash install-xui-dual443.sh
```

**单域名非交互安装**。将 `node.example.com` 换成自己的域名。这条命令使用默认的美国英文首页。

```bash
bash install-xui-dual443.sh --domain node.example.com
```

**可选的双域名安装**。以下示例将管理面板放在 `panel.example.com` 的高位端口，将静态首页和两个节点放在 `node.example.com`。Certbot 签发一张同时包含这两个域名的 SAN 证书。请替换示例域名和邮箱。

```bash
bash install-xui-dual443.sh \
  --domain node.example.com \
  --panel-domain panel.example.com \
  --region SG --sg-lang zh-Hant \
  --email admin@example.com
```

| 参数 | 作用 |
| --- | --- |
| `--domain` | 节点和公开静态站点使用的域名。 |
| `--panel-domain` | 可选，指定独立面板域名。默认与 `--domain` 共用域名。 |
| `--region` | 选择静态页面版本，支持 `US`、`JP`、`HK`、`DE`、`TW`、`SG`。非交互运行默认 `US`。 |
| `--sg-lang` | 新加坡页面语言，`en` 为英语，`zh-Hant` 为繁体中文，默认 `en`。 |
| `--email` | 可选，用于注册 ACME 账户。 |
| `--panel-port` | 可选，指定面板 TCP 端口。省略时，安装器在 `49152`–`65535` 中选择空闲端口并打印。按实际端口放行即可。 |

### 首页地区

每个地区首页收录 12 个当地网站。可通过快捷入口、交通出行、公共服务、文化和新闻分类浏览，也可按站名、域名或简介搜索。点击书签可将网站收藏到当前浏览器。页面包含地区全景图，图片、样式和脚本都嵌入一个 HTML 文件。

| 地区 | 页面语言 | 收录示例 |
| --- | --- | --- |
| `US` 纽约 | 英语 | MTA、NYC311、大都会艺术博物馆 |
| `JP` 东京 | 日语 | 东京地铁、气象厅、东京国立博物馆 |
| `HK` 香港 | 香港繁体中文 | 港铁、香港天文台、M+ |
| `DE` 柏林 | 德语 | BVG、柏林市政服务、柏林爱乐 |
| `TW` 台北 | 台湾繁体中文 | 台铁、中央气象署、国家两厅院 |
| `SG` 新加坡 | 英语或繁体中文 | 陆交局、LifeSG、滨海艺术中心 |

页面地区和语言只控制公开站点展示。两个客户端链接始终使用 `--domain` 指定的主机名和端口 `443`。可用 `bash install-xui-dual443.sh --help` 查看全部参数。

## 安装后

首次安装会随机生成面板用户名、密码和访问路径，并保存这些凭据与选定的面板端口。以 root 查看运行目录中的 `xui.log`（权限 `0600`），可取得面板的完整 HTTPS 地址、端口、用户名、密码、API Token 和两个可导入的客户端链接。请将文件保存在私有位置，避免随工单、截图或代码提交分享。

同一服务器继续安装时，在原私有目录重新运行 `bash install-xui-dual443.sh` 即可。脚本会沿用已保存的域名、端口和用户名。用浏览器访问 `https://站点域名/` 可查看首页，面板请打开日志里的完整地址。

**已安装的服务器升级首页**可在原私有目录下载新版脚本，然后运行 `--page-only`。它使用已保存的地区，可以在线替换旧时钟页，手工修改过的 `/var/www/xui-dual443/index.html` 会保留。

```bash
cd /root/newnginx-install
curl -fL --retry 3 https://raw.githubusercontent.com/liuli9914-bitch/newNginx/main/install-xui-dual443.sh -o install-xui-dual443.sh
bash install-xui-dual443.sh --page-only
```

切换到新加坡繁体中文版可运行 `bash install-xui-dual443.sh --page-only --region SG --sg-lang zh-Hant`。维护模板时，修改 `pages/` 下的 HTML、样式、脚本或地区数据，再运行 `python3 scripts/bundle-pages.py` 将修改打包到单文件安装器。使用 `python3 pages/render.py DE - berlin.html` 可以在本地预览德语页。

证书通过 Certbot 的 HTTP-01 验证签发，`certbot.timer` 负责续期。续期成功后，部署钩子会让 Nginx 和 3x-ui 加载新证书。可运行 `systemctl list-timers certbot.timer` 查看下次检查时间。
