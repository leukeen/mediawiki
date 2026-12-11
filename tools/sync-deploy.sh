#!/usr/bin/env bash
#
# sync-deploy.sh —— 按 deploy/manifest.tsv 的登记，把服务器上的目标同步成表里描述的样子
#
# 支持两种条目：
#   1. 单文件：  robots.txt<TAB>/www/wwwroot/test.wiki.leukeen.com/robots.txt
#      → 内容一致跳过，不同则覆盖
#   2. 目录镜像：static/<TAB>/www/wwwroot/test.wiki.leukeen.com/static-lfcwiki/
#      → 用 rsync -a --delete 整目录对齐，目标里多出来的文件会被删掉
#      注意：目录条目必须以 / 结尾，目标也建议以 / 结尾，语义更清楚
#
# 删除规则：
#   · 单文件：从表里删掉一行 → 服务器上对应文件删除
#   · 目录：从表里删掉一行 → 只提示，不自动删除（避免一次手滑清空整个目录）
#   · 从来不是脚本管过的东西 → 不碰
#
# 用法：
#   sudo bash tools/sync-deploy.sh              # 同步（含删除）
#   sudo bash tools/sync-deploy.sh --dry-run    # 只看会做什么
#   sudo bash tools/sync-deploy.sh --no-prune   # 只增改，不删除
#
set -euo pipefail

# ---- 定位仓库根与 deploy 目录 ----------------------------------------------
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$REPO_ROOT/deploy"
MANIFEST="$SRC/manifest.tsv"

# 状态文件：记录上次同步管过哪些路径，删除只在这份名单里挑
STATE_DIR="${STATE_DIR:-/var/lib/lfcwiki-deploy}"
STATE_FILE="$STATE_DIR/state.tsv"

DRY_RUN=0
ALLOW_ANY=0
PRUNE=1
SKIP_NGINX_RELOAD=0

# ---- 解析参数 --------------------------------------------------------------
while [ $# -gt 0 ]; do
	case "$1" in
		-n|--dry-run)      DRY_RUN=1 ;;
		--no-prune)        PRUNE=0 ;;
		--allow-any)       ALLOW_ANY=1 ;;
		--no-nginx-reload) SKIP_NGINX_RELOAD=1 ;;
		--source)          shift; SRC="${1:-}"; MANIFEST="$SRC/manifest.tsv" ;;
		-h|--help)
			sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'
			exit 0 ;;
		*)
			echo "未知参数：$1（用 --help 查看用法）" >&2
			exit 2 ;;
	esac
	shift
done

# ---- 前置检查 --------------------------------------------------------------
[ -d "$SRC" ]      || { echo "找不到 deploy 目录：$SRC" >&2; exit 1; }
[ -f "$MANIFEST" ] || { echo "找不到映射表：$MANIFEST" >&2; exit 1; }

if [ "$(id -u)" -ne 0 ] && [ "$DRY_RUN" -eq 0 ]; then
	echo "需要 root 权限写入这些路径，请用 sudo 运行。" >&2
	exit 1
fi

# 表里出现目录条目时才需要 rsync，提前拦住，免得到一半才失败
if awk -F'\t' '/^[[:space:]]*#/ {next} NF>=2 && $1 ~ /\/[[:space:]]*$/ {found=1; exit} END{exit !found}' "$MANIFEST"; then
	command -v rsync >/dev/null 2>&1 || { echo "映射表里有目录条目，但系统没装 rsync。" >&2; exit 1; }
fi

NGINX_TOUCHED=0
COPIED=0
SKIPPED=0
MIRRORED=0
REMOVED=0
FAILED=0

NEW_STATE="$(mktemp)"
DIR_PREFIXES="$(mktemp)"
trap 'rm -f "$NEW_STATE" "$DIR_PREFIXES"' EXIT

# ---- 主循环：按表逐行同步 --------------------------------------------------
while IFS=$'\t' read -r local_rel target _rest || [ -n "${local_rel:-}" ]; do
	local_rel="${local_rel%$'\r'}"
	target="${target%$'\r'}"

	case "$local_rel" in ''|'#'*) continue ;; esac

	if [ -z "${target:-}" ]; then
		echo "映射表格式错误（缺目标路径）：$local_rel" >&2
		FAILED=$((FAILED + 1))
		continue
	fi

	# ---- 安全网：只允许 /www/ 下 -------------------------------------------
	case "$target" in
		/www/*) ;;
		*)
			if [ "$ALLOW_ANY" -ne 1 ]; then
				echo "跳过（不在 /www/ 下）：$target" >&2
				continue
			fi
			;;
	esac

	# =====================================================================
	# 条目类型一：目录镜像（源以 / 结尾）
	# =====================================================================
	case "$local_rel" in
		*/)
			src_dir="$SRC/${local_rel%/}"
			dest_dir="${target%/}"

			if [ ! -d "$src_dir" ]; then
				echo "映射表登记了目录，但不存在：$local_rel" >&2
				FAILED=$((FAILED + 1))
				continue
			fi

			# 目标若是软链接，rsync --delete 会顺着链接删到别处，直接拒绝
			if [ -L "$dest_dir" ]; then
				echo "跳过（目标是软链接，拒绝镜像）：$dest_dir" >&2
				FAILED=$((FAILED + 1))
				continue
			fi

			# 记进状态，供下次判断；目录条目带结尾 / 以便区分
			printf '%s/\n' "$dest_dir" >> "$NEW_STATE"
			# 同时登记源前缀，反向检查时跳过这些目录里的文件
			printf '%s\n' "$local_rel" >> "$DIR_PREFIXES"

			if [ "$DRY_RUN" -eq 1 ]; then
				rsync -a --delete --dry-run -i "$src_dir/" "$dest_dir/" \
					| sed 's/^/[dry] /'
				MIRRORED=$((MIRRORED + 1))
			else
				# -a 保留时间与权限；--delete 让目标与源完全一致
				rsync -a --delete "$src_dir/" "$dest_dir/"
				case "$dest_dir" in
					/www/wwwroot/*) chown -R www:www "$dest_dir" ;;
					*)              chown -R root:root "$dest_dir" ;;
				esac
				echo "镜像 $src_dir/ -> $dest_dir/"
				MIRRORED=$((MIRRORED + 1))
			fi

			case "$dest_dir" in
				/www/server/panel/vhost/nginx/*) NGINX_TOUCHED=1 ;;
			esac
			;;

	# =====================================================================
	# 条目类型二：单文件
	# =====================================================================
		*)
			src_file="$SRC/$local_rel"

			if [ ! -f "$src_file" ]; then
				echo "映射表登记了但文件不存在：$local_rel" >&2
				FAILED=$((FAILED + 1))
				continue
			fi

			if [ -d "$target" ]; then
				echo "跳过（目标是目录，不是文件）：$target" >&2
				continue
			fi

			printf '%s\n' "$target" >> "$NEW_STATE"

			if [ -f "$target" ] && cmp -s "$src_file" "$target"; then
				SKIPPED=$((SKIPPED + 1))
				continue
			fi

			case "$target" in
				/www/wwwroot/*) owner="www"; group="www" ;;
				*)              owner="root"; group="root" ;;
			esac

			if [ "$DRY_RUN" -eq 1 ]; then
				echo "[dry] 写入 $local_rel -> $target  ($owner:$group)"
				COPIED=$((COPIED + 1))
			else
				install -D -m 0644 "$src_file" "$target"
				chown "$owner:$group" "$target"
				echo "写入 $target  ($owner:$group)"
				COPIED=$((COPIED + 1))

				case "$target" in
					/www/server/panel/vhost/nginx/*) NGINX_TOUCHED=1 ;;
				esac
			fi
			;;
	esac
done < "$MANIFEST"

# ---- 删除：上次管过、这次不在表里 ------------------------------------------
if [ "$PRUNE" -eq 1 ] && [ -f "$STATE_FILE" ]; then
	while IFS= read -r old_path; do
		[ -n "$old_path" ] || continue

		# 这次还在表里，保留（目录条目状态里带 /，逐字比对）
		if grep -qxF -- "$old_path" "$NEW_STATE" 2>/dev/null; then
			continue
		fi

		case "$old_path" in
			*/)
				# 目录条目从表里移除：只提示，不自动删树
				[ -e "${old_path%/}" ] && \
					echo "注意：目录 ${old_path%/} 已不在表里，但不会自动删除，需要时请手工处理。" >&2
				continue
				;;
		esac

		[ -e "$old_path" ] || continue

		# 状态文件被写坏也不允许删 /www/ 之外的东西
		case "$old_path" in
			/www/*) ;;
			*) echo "拒绝删除（不在 /www/ 下）：$old_path" >&2; continue ;;
		esac

		if [ "$DRY_RUN" -eq 1 ]; then
			echo "[dry] 删除 $old_path（表里已移除）"
			REMOVED=$((REMOVED + 1))
		else
			rm -f -- "$old_path"
			echo "删除 $old_path（表里已移除）"
			REMOVED=$((REMOVED + 1))

			case "$old_path" in
				/www/server/panel/vhost/nginx/*) NGINX_TOUCHED=1 ;;
			esac
		fi
	done < "$STATE_FILE"
fi

# ---- 反向检查：deploy 里有、表里没登记的文件 -------------------------------
UNLISTED=0
while IFS= read -r -d '' f; do
	rel="${f#"$SRC"/}"
	[ "$rel" = "manifest.tsv" ] && continue
	case "$rel" in .*) continue ;; esac

	# 落在某个镜像目录里的文件，由目录条目统一管理，不用逐条登记
	IN_MIRROR=0
	while IFS= read -r prefix; do
		[ -n "$prefix" ] || continue
		case "$rel" in "$prefix"*) IN_MIRROR=1; break ;; esac
	done < "$DIR_PREFIXES"
	[ "$IN_MIRROR" -eq 1 ] && continue

	# 目录条目本身在表里体现为 "目录名/" 这一行
	if ! grep -q -F -- "$rel"$'\t' "$MANIFEST" 2>/dev/null; then
		echo "未登记（不会同步）：$rel" >&2
		UNLISTED=$((UNLISTED + 1))
	fi
done < <(find "$SRC" -type f -print0)

# ---- 收尾 ------------------------------------------------------------------
echo "---"
echo "写入 $COPIED 个，跳过 $SKIPPED 个，镜像目录 $MIRRORED 个，删除 $REMOVED 个，未登记 $UNLISTED 个，异常 $FAILED 个"

if [ "$DRY_RUN" -eq 1 ]; then
	echo "dry-run 模式，未做任何修改。"
	exit 0
fi

mkdir -p "$STATE_DIR"
sort -u "$NEW_STATE" > "$STATE_FILE"
echo "状态已记录：$STATE_FILE"

if [ "$NGINX_TOUCHED" -eq 1 ] && [ "$SKIP_NGINX_RELOAD" -eq 0 ]; then
	echo "--- nginx 配置有变更，开始校验 ---"
	if nginx -t; then
		nginx -s reload
		echo "nginx 已重载"
	else
		echo "nginx 配置校验失败，未重载。请检查上面的报错。" >&2
		exit 1
	fi
fi

[ "$FAILED" -eq 0 ] || exit 1