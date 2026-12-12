#!/usr/bin/env python3
"""把站酷快乐体子集化到关于页实际用到的字形。

背景：ZCOOLKuaiLe 全量 2.6MB，App 里只在关于页显示一句
「只想和你看❤」（❤ 本就不在字体里，走系统回退）。Flutter 字体
无论用不用都打包，懒加载救不了体积，子集化才是真修复：
2.6MB -> 约 30KB（ASCII + 常用标点 + 该句汉字）。

用法（需要完整原字体，OFL 授权，可从站酷官网 / Google Fonts
下载 ZCOOL KuaiLe Regular）：
    pip install fonttools
    python3 tool/subset_about_font.py /path/to/ZCOOLKuaiLe-Regular.ttf

⚠️ 关于页文案若改字，必须把新字加进 TEXT 重新跑本脚本，
否则新字会回退系统字体（一眼能看出来）。
"""
import string
import subprocess
import sys
from pathlib import Path

TEXT = "只想和你看"
# ASCII 可打印 + 常用中文标点，留一点余量给版本号/标点微调。
EXTRA = string.printable + "，。！？、；：「」『』（）【】《》〈〉—…·～"
OUT = Path(__file__).resolve().parent.parent / "assets/fonts/ZCOOLKuaiLe-Regular.ttf"


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    src = sys.argv[1]
    unicodes = ",".join(f"U+{ord(c):04X}" for c in sorted(set(TEXT + EXTRA)))
    subprocess.run(
        [
            sys.executable, "-m", "fontTools.subset", src,
            f"--output-file={OUT}",
            f"--unicodes={unicodes}",
            "--layout-features=*",
            "--name-IDs=*",
            "--notdef-glyph",
            "--notdef-outline",
            "--recommended-glyphs",
        ],
        check=True,
    )
    print(f"written {OUT} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
