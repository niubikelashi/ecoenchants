#!/usr/bin/env bash
# EcoEnchants 自动更新构建脚本
# 从上游仓库拉取最新代码并构建插件 jar
set -euo pipefail

REPO_DIR="/workspace/EcoEnchants"
DIST_DIR="/workspace/EcoEnchants-dist"
LOG_FILE="/workspace/EcoEnchants-dist/update.log"
UPSTREAM_URL="https://github.com/Auxilor/EcoEnchants.git"

# 代理设置（沙箱环境必需）
export JAVA_TOOL_OPTIONS="-Dhttp.proxyHost=127.0.0.1 -Dhttp.proxyPort=18080 -Dhttps.proxyHost=127.0.0.1 -Dhttps.proxyPort=18080 -Dhttp.nonProxyHosts=localhost|127.0.0.1"

mkdir -p "$DIST_DIR"

echo "=========================================="
echo "[$(date '+%Y-%m-%d %H:%M:%S')] 开始 EcoEnchants 自动更新构建"
echo "=========================================="

cd "$REPO_DIR"

# 记录当前版本
OLD_VERSION=$(git rev-parse HEAD 2>/dev/null || echo "unknown")
echo "当前版本: $OLD_VERSION"

# 拉取最新代码
echo ">>> 拉取上游最新代码..."
git fetch origin master
LOCAL=$(git rev-parse HEAD)
REMOTE=$(git rev-parse origin/master)

if [ "$LOCAL" = "$REMOTE" ] && [ -f "$DIST_DIR/EcoEnchants.jar" ]; then
    echo "上游无新提交，且已有构建产物，跳过构建。"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] 跳过构建（无更新）" >> "$LOG_FILE"
    exit 0
fi

echo "检测到新版本，开始更新..."
git merge origin/master
NEW_VERSION=$(git rev-parse HEAD)
echo "更新到版本: $NEW_VERSION"

# 清理旧构建产物
echo ">>> 清理旧构建产物..."
./gradlew clean --no-daemon -q

# 构建
echo ">>> 开始构建..."
./gradlew build --full-stacktrace --no-daemon 2>&1 | tee -a "$LOG_FILE"

# 查找构建产物
# EcoEnchants 使用 libreforge 加载器分发模型：
# - libreforgeJar 输出（libreforge-*-shadow.jar）：libreforge 框架的 shadow jar
# - shadowJar 输出（EcoEnchants-*-all.jar）：EcoEnchants 代码+配置+libreforge loader
#
# 运行时 loader 通过 getResourceAsStream("libreforge-{version}-shadow.jar")
# 从插件 jar 中提取嵌入的 libreforge 框架 jar，加载为独立的 libreforge 插件。
# 因此需要把 libreforge shadow jar 作为嵌入文件添加到插件 jar 的根目录。
LOADER_JAR=$(find "$REPO_DIR/build/libreforge-relocated" -name "libreforge-*-shadow.jar" -type f | head -1)
PLUGIN_JAR=$(find "$REPO_DIR/build/libs" -name "*-all.jar" -type f | head -1)

if [ -z "$LOADER_JAR" ] || [ -z "$PLUGIN_JAR" ]; then
    echo "错误: 未找到构建产物 jar 文件!"
    echo "  加载器 jar: $LOADER_JAR"
    echo "  插件 jar: $PLUGIN_JAR"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] 构建失败 - 未找到 jar" >> "$LOG_FILE"
    exit 1
fi

echo ">>> 加载器 jar: $LOADER_JAR"
echo ">>> 插件 jar: $PLUGIN_JAR"

# 以插件 jar 为基础，添加嵌入的 libreforge jar
echo ">>> 将 libreforge shadow jar 嵌入到插件 jar..."
TMP_DIR=$(mktemp -d)
cp "$PLUGIN_JAR" "$TMP_DIR/EcoEnchants.jar"
LOADER_NAME=$(basename "$LOADER_JAR")
cp "$LOADER_JAR" "$TMP_DIR/$LOADER_NAME"
cd "$TMP_DIR"
zip -q EcoEnchants.jar "$LOADER_NAME"
cd "$REPO_DIR"

# 验证结果
ECO_CLASS=$(unzip -l "$TMP_DIR/EcoEnchants.jar" 2>/dev/null | grep -c "ecoenchants")
ENCHANTS_CFG=$(unzip -l "$TMP_DIR/EcoEnchants.jar" 2>/dev/null | grep -c "enchants/")
EMBEDDED_JAR=$(unzip -l "$TMP_DIR/EcoEnchants.jar" 2>/dev/null | grep -c "libreforge.*shadow.jar")
echo ">>> 验证: ecoenchants类=$ECO_CLASS enchants配置=$ENCHANTS_CFG 嵌入jar=$EMBEDDED_JAR"

if [ "$ECO_CLASS" -eq 0 ] || [ "$ENCHANTS_CFG" -eq 0 ] || [ "$EMBEDDED_JAR" -eq 0 ]; then
    echo "错误: 插件 jar 内容不完整!"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] 验证失败" >> "$LOG_FILE"
    rm -rf "$TMP_DIR"
    exit 1
fi

# 复制到分发目录
echo ">>> 复制产物到 $DIST_DIR..."
cp "$TMP_DIR/EcoEnchants.jar" "$DIST_DIR/EcoEnchants.jar"
rm -rf "$TMP_DIR"

# 获取版本信息
JAR_SIZE=$(du -h "$DIST_DIR/EcoEnchants.jar" | cut -f1)
echo "构建完成!"
echo "  版本: $NEW_VERSION"
echo "  文件: $DIST_DIR/EcoEnchants.jar"
echo "  大小: $JAR_SIZE"
echo "[$(date '+%Y-%m-%d %H:%M:%S')] 构建成功 - 版本: $NEW_VERSION - 大小: $JAR_SIZE" >> "$LOG_FILE"
echo "=========================================="
