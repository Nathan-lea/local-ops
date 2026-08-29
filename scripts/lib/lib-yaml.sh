#!/usr/bin/env bash
# ==============================================================================
# local-ops YAML 解析库
# 使用 Python 3 解析 YAML（无需 yq 依赖）
# 用法: source 此文件，然后调用 yaml_get / yaml_list 等函数
# ==============================================================================

# 辅助：执行内嵌 Python 脚本，静默错误
_py() {
    local script="$1"
    python3 -c "$script" 2>/dev/null
}

# 获取标量值: yaml_get "health_check.disk_warning_percent" file.yaml
yaml_get() {
    local path="$1" file="$2"
    _py "
import yaml, sys, functools
d = yaml.safe_load(open('$file'))
keys = '$path'.split('.')
try:
    result = functools.reduce(lambda d, k: d[int(k)] if isinstance(d, list) else d[k], keys, d)
except (KeyError, IndexError, TypeError):
    sys.exit(1)
if result is None:
    sys.exit(1)
print(result)
"
}

# 获取列表: yaml_list "packages.pacman" file.yaml → 每行一项
yaml_list() {
    local path="$1" file="$2"
    _py "
import yaml, sys, functools
d = yaml.safe_load(open('$file'))
keys = '$path'.split('.')
try:
    result = functools.reduce(lambda d, k: d[int(k)] if isinstance(d, list) else d[k], keys, d)
except (KeyError, IndexError, TypeError):
    sys.exit(1)
if isinstance(result, list):
    for item in result:
        print(item)
elif result is not None:
    print(result)
"
}

# 从对象列表提取字段: yaml_list_objects "docker_apps" "name" file.yaml
yaml_list_objects() {
    local path="$1" key="$2" file="$3"
    _py "
import yaml, sys, functools
d = yaml.safe_load(open('$file'))
keys = '$path'.split('.')
try:
    result = functools.reduce(lambda d, k: d[int(k)] if isinstance(d, list) else d[k], keys, d)
except (KeyError, IndexError, TypeError):
    sys.exit(1)
if isinstance(result, list):
    for item in result:
        if isinstance(item, dict) and '$key' in item:
            print(item['$key'])
"
}

# 从对象列表提取多个字段: yaml_get_objects "docker_apps" "name,enabled" file.yaml
# 返回: name1|true, name2|false 每行
yaml_get_objects() {
    local path="$1" fields="$2" file="$3"
    IFS=',' read -ra field_list <<< "$fields"
    local py_fields="["
    local first=true
    for f in "${field_list[@]}"; do
        $first && py_fields+="'${f}'" || py_fields+=",'${f}'"
        first=false
    done
    py_fields+="]"
    _py "
import yaml, sys, functools
d = yaml.safe_load(open('$file'))
keys = '$path'.split('.')
try:
    result = functools.reduce(lambda d, k: d[int(k)] if isinstance(d, list) else d[k], keys, d)
except (KeyError, IndexError, TypeError):
    sys.exit(1)
if isinstance(result, list):
    for item in result:
        if isinstance(item, dict):
            vals = [str(item.get(f, '')) for f in $py_fields]
            print('|'.join(vals))
"
}

# 检查键是否存在: yaml_has "packages" file.yaml
yaml_has() {
    local path="$1" file="$2"
    _py "
import yaml, sys, functools
d = yaml.safe_load(open('$file'))
keys = '$path'.split('.')
try:
    result = functools.reduce(lambda d, k: d[int(k)] if isinstance(d, list) else d[k], keys, d)
except (KeyError, IndexError, TypeError):
    sys.exit(1)
sys.exit(0 if result is not None else 1)
"
}
