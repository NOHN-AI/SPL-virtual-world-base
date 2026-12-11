# -*- coding: utf-8 -*-
"""GDScript 静态体检：括号平衡 + preload 路径存在性 + 关键符号交叉引用。

Godot 引擎不在本机，无法跑 `--check-only`，所以用静态检查替代能查的部分。
查不了的（类型错误、API 误用）不在本工具覆盖范围内，别当它通过了。

用法：python check_gdscript.py <godot-world目录> <脚本相对路径> [...]
"""
import os
import re
import sys


def strip_code(s):
    """去掉字符串字面量与行注释，便于数括号。"""
    s = re.sub(r'"[^"\n]*"', '""', s)
    s = re.sub(r"'[^'\n]*'", "''", s)
    s = re.sub(r'#.*', '', s)
    return s


def check_balance(path, text):
    t = strip_code(text)
    issues = []
    for a, b, name in (('(', ')', 'paren'), ('[', ']', 'bracket'), ('{', '}', 'brace')):
        ca, cb = t.count(a), t.count(b)
        if ca != cb:
            issues.append("%s 不平衡: %s=%d %s=%d" % (name, a, ca, b, cb))
    return issues


def check_preloads(root, text):
    issues = []
    for m in re.findall(r'preload\(\s*"(res://[^"]+)"\s*\)', text):
        disk = os.path.join(root, m[len("res://"):].replace("/", os.sep))
        if not os.path.isfile(disk):
            issues.append("preload 目标不存在: %s (期望 %s)" % (m, disk))
    return issues


def check_symbols(text, names):
    """确认关键符号在文件里确实出现（防改名后漏改）。"""
    issues = []
    for n in names:
        if not re.search(r'\b' + re.escape(n) + r'\b', text):
            issues.append("关键符号未找到: %s" % n)
    return issues


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 1
    root = sys.argv[1]
    files = sys.argv[2:]
    total = 0
    for rel in files:
        path = os.path.join(root, rel)
        if not os.path.isfile(path):
            print("[MISS] %s" % rel)
            total += 1
            continue
        with open(path, encoding="utf-8") as f:
            text = f.read()
        issues = check_balance(path, text) + check_preloads(root, text)
        if rel.endswith("main.gd"):
            issues += check_symbols(text, [
                "CHAR_ROLE", "VOCATION_GROUP", "CHAR_L1", "TINTS",
                "_make_agent", "PLAYER_MODELS",
            ])
        # 制表符/空格混用检查（GDScript 缩进敏感）
        indent_lines = [i + 1 for i, ln in enumerate(text.splitlines())
                        if ln.startswith("    ")]
        if indent_lines:
            issues.append("第 %s 行用空格缩进（Godot 侧统一用 Tab）"
                          % ", ".join(map(str, indent_lines[:5])))
        if issues:
            print("[ISSUES] %s" % rel)
            for it in issues:
                print("    - %s" % it)
            total += len(issues)
        else:
            print("[OK] %s" % rel)
    print("---")
    print("问题总数: %d" % total)
    return 0 if total == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
