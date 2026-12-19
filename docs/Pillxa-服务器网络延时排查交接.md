# Pillxa 学校服务器网络延时排查交接

2026-11-21 · 时间统一为北京时间（UTC+8）

已在现场 Android 平板上复现“刷新待摆清单”持续加载约 4 秒。请优先核对 **15:36:22 至 15:36:28 的 `GET /pillxai/preparation`**，提供 Nginx 收到该请求的时间、状态码、请求总耗时和上游响应耗时。这样可以区分等待主要发生在代理转发前后，还是应用处理期间。

## 平板现场复现

| 操作 | 2026-11-21 实测 |
| --- | --- |
| 待摆清单刷新 | 华为 BTKR-W00，Android 12。前台运行 Flutter Debug 开发包 0.1.0。4 次独立点击后，首次观察到列表重新可见分别为 4.00、3.81、4.09、3.88 秒。屏幕采样间隔约 0.3 秒，这些数值是界面可用时间的观测上界。4 次均恢复。 |
| 可用于查日志的一次 | 北京时间 **15:36:22.706** 发起点击，约 **15:36:26.6** 已见列表。学校宿主机转发后的路径为 `/preparation`。 |
| 同一平板的公开 HTTPS 对照 | 使用 Android HTTPS 客户端各发 3 次 GET。live 总耗时 83、93、97 ms，ready 为 64、102、84 ms，全部 HTTP 200。健康检查使用独立进程，业务计时来自实际 App 界面。 |
| 动画 | Flutter 图层采样中，刷新期间保留的最近 126 个呈现间隔每轮中位数均为 16.7 ms。另做两轮侧栏收起与展开，分别在动画开头或末尾观察到 33–50 ms 间隔，中段大多为 16.7 ms。同机正式包 0.2.3 的动画尚未测量。 |

按当前仓库代码，首页刷新期间会隐藏原列表，等最新清单返回再显示。服务端每次生成清单都会遍历长者，逐人查询当前处方与历史覆盖；其中会读取历史任务快照，带药品图片的数据在模型校验时还会解码并重新编码 PNG。如果 Nginx 显示该请求的上游耗时接近 4 秒，请应用维护人员分别计时处方读取、历史快照读取与解析、计划计算。各步骤对本次线上请求的实际贡献仍待服务端数据确认。

## 服务入口与测点

Android 平板和 Windows 客户端默认访问 `https://ixd.sjtu.edu.cn/pillxai`（HTTPS，TCP 443）。按项目部署配置，学校 Nginx 将 `/pillxai/` 下的请求去掉该前缀后转发到宿主机 `127.0.0.1:8068`，由 FastAPI 处理，数据库为 PostgreSQL。下列两个 GET 接口均无需登录。

| 用途 | 从客户端网络访问 | 从学校服务器本机访问 |
| --- | --- | --- |
| API 存活，仅由应用返回状态 | `https://ixd.sjtu.edu.cn/pillxai/health/live` | `http://127.0.0.1:8068/health/live` |
| 服务就绪，额外取数据库连接并查询版本表 | `https://ixd.sjtu.edu.cn/pillxai/health/ready` | `http://127.0.0.1:8068/health/ready` |

## 开发电脑对照样本

11 月 21 日 15:23:09–15:23:12，从一台 Windows 开发电脑交替访问上述公网接口，每次新建 curl 进程。下表按采样顺序列出总耗时。故障终端和这台电脑是否共用网络尚待确认。

| 接口 | 第 1 次 | 第 2 次 | 第 3 次 | HTTP 状态 |
| --- | ---: | ---: | ---: | --- |
| live | 151 ms | 47 ms | 57 ms | 3 次均为 200 |
| ready | 35 ms | 37 ms | 40 ms | 3 次均为 200 |

最慢的 151 ms 样本中，从请求开始到 DNS 完成为 45 ms，到 TCP 连通为 45 ms，到 TLS 完成为 142 ms，到首字节为 151 ms。六次连接均报告对端 `198.18.0.27`，该地址属于基准测试保留网段，无法由此确定学校服务器的公网 IP。现场请记录 VPN、系统代理或网络代理的启用情况。这组短时健康检查没有覆盖实际业务操作。

## 故障出现时如何采样

1. **先记一次用户实际看到的慢操作。** 记录开始时间（精确到秒）、页面及操作、等到何时能用、是否超时、设备和应用版本、接入网络及 VPN 状态。例如可记录“打开处方管理，点击后等了 ___ 秒才出现列表”。若使用平板，可在同一 Wi-Fi 的 Windows 电脑同步执行下方命令，并注明采样设备。
2. **在故障网络测，再换网络对照。** 在 PowerShell 粘贴以下整段。故障网络测完后，尽量用同一台电脑改连手机热点，在相近时段再测一轮。保留每行输出和超时报错，并标明每轮网络。每轮只有 6 次顺序请求。

```powershell
$base = 'https://ixd.sjtu.edu.cn/pillxai'
$fmt = 'http=%{http_code} peer=%{remote_ip} dns=%{time_namelookup} tcp=%{time_connect} tls=%{time_appconnect} first=%{time_starttransfer} total=%{time_total}\n'
foreach ($round in 1..3) {
    foreach ($probe in 'live', 'ready') {
        Write-Output "[$([DateTimeOffset]::Now.ToString('o'))] $probe"
        curl.exe -sS --connect-timeout 5 --max-time 20 -o NUL -w $fmt "$base/health/$probe"
    }
    Start-Sleep -Seconds 1
}
```

输出单位为秒，各字段均从请求开始累计。对成功的直连 HTTPS 请求，`tcp − dns` 近似建连耗时，`tls − tcp` 近似 TLS 握手耗时，`first − tls` 包含请求传输、代理转发、服务处理及首字节回传。启用代理时，请结合实际代理路径解释各段。

3. **请学校服务器维护人员在同一时段做本机对照。** 在宿主机运行以下只读命令。保留采样时间、状态和耗时。如果已有 Nginx 访问日志，请给出对应时间窗内的路径模板、状态码及已有的 `$request_time`、`$upstream_response_time`（秒）。应用访问日志按部署配置默认关闭，某项计时未采集可直接注明。

```sh
for round in 1 2 3; do
  for probe in live ready; do
    date -Iseconds
    curl -sS --max-time 20 -o /dev/null \
      -w "$probe http=%{http_code} first=%{time_starttransfer} total=%{time_total}\n" \
      "http://127.0.0.1:8068/health/$probe"
  done
  sleep 1
done
```

## 如何判断下一步

| 同时段现象 | 优先核查 |
| --- | --- |
| 故障网络慢，热点和服务器本机快 | 比较两条网络的 DNS、连接对端、TCP 和 TLS 分段，核对 Wi-Fi、出口和代理路径。 |
| 两条客户端网络都慢，服务器本机快 | 对齐公网请求与 Nginx 总耗时、上游耗时，检查学校入口和代理转发。 |
| 本机 live 快，ready 反复慢或返回 503 | 检查 API 获取数据库连接的等待、PostgreSQL 状态及版本表查询。 |
| 本机 live 和 ready 同时变慢 | 对照当时的 API 容器 CPU、宿主机负载和磁盘 I/O，查看是否与部署、备份重合。 |
| 两个健康接口都快，业务页面仍慢 | 记录该操作发出多少请求、各自用时及全部响应后到页面可用的时间。例如长者列表对应 `GET /pillxai/residents`，请维护人员按路径和时间匹配业务记录。 |

**请回传**一次慢操作的起止时间与耗时、故障网络和对照网络的逐次输出、同期服务器本机结果，以及据此判断的慢段。业务记录只需路径模板、状态码和耗时，请去掉查询参数、个人标识、令牌、Cookie 和请求或响应正文。
