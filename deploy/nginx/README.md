# deploy/nginx

## 这个目录是什么

`nginx.conf` 是服务器 `/www/server/nginx/conf/nginx.conf` 的**精确副本**（2026-12-15 拉取，2722 字节）。入 git 的原因不是要做配置真源，而是这份文件里有一行站点生死攸关的内容，而它不在任何 vhost 里。

## 为什么必须入库

nginx 的 `fastcgi_cache_path` 只能声明在 `http` 块，也就是主配置。写不进站点 vhost。

站点 vhost 里的 `fastcgi_cache LFCWIKI;` 依赖这一行声明的缓存区。这一行丢了，`nginx -t` 直接报引用失败，站点起不来。

而主配置是宝塔面板生成的，面板升级时会被自己的模板重写，手工增补的内容消失。

## 手工增补的内容

只有一行，位于文件末尾、`include /www/server/panel/vhost/nginx/*.conf;` **之前**：

    fastcgi_cache_path /www/cache/wiki levels=1:2 keys_zone=LFCWIKI:32m max_size=1024m inactive=60m use_temp_path=off;

位置不能变。`fastcgi_cache_path` 必须在 `include vhost` 之前求值，否则 vhost 里引用 `LFCWIKI` 时缓存区还不存在。

## 与 vhost 的分工

| 文件 | 放什么 | 数量 |
| --- | --- | --- |
| `deploy/nginx/nginx.conf`（本目录） | `fastcgi_cache_path` 声明、全局 fastcgi 超时、gzip | 全局一份 |
| `deploy/test.wiki.leukeen.com.conf` | `fastcgi_cache` 开关、key、有效期、放行规则、`X-LFC-Cache` 头 | 每站点一份 |

## 宝塔升级后怎么恢复

**先检查，别直接覆盖。**

    grep -c 'keys_zone=LFCWIKI' /www/server/nginx/conf/nginx.conf

返回 `1` 表示还在，什么都不用做。返回 `0` 表示被覆盖了，需要补回那一行：

    sed -i '/include \/www\/server\/panel\/vhost\/nginx\/\*\.conf;/i fastcgi_cache_path /www/cache/wiki levels=1:2 keys_zone=LFCWIKI:32m max_size=1024m inactive=60m use_temp_path=off;' /www/server/nginx/conf/nginx.conf
    nginx -t && nginx -s reload

**不要用本目录的文件整份 cp 回去。** 宝塔升级后可能改动了其他指令（新的 nginx 版本参数、新的默认值），整份覆盖会把面板的新改动一起冲掉。只用 grep + sed 补那一行。

## 与 vhost 的一致性核对

    diff <(sed '/^fastcgi_cache_path/d' /www/server/nginx/conf/nginx.conf) \
         <(sed '/^fastcgi_cache_path/d' deploy/nginx/nginx.conf)

只应该看到和宝塔版本升级相关的差异。如果出现和缓存无关的差异，说明服务器被别的手工改过，需要人工看。
