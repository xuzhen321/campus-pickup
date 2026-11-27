import re
import unicodedata
from io import BytesIO
from threading import Lock

from PIL import Image, ImageOps, UnidentifiedImageError

SEPARATOR = r"\s*[-‐–—·]\s*"
SHELF_CODE = re.compile(r"(?<![A-Z0-9])([A-Z][0-9]{1,3})" + SEPARATOR + r"([0-9]{1,2})" + SEPARATOR + r"([0-9]{4})(?![0-9])")
PICKUP_CODE = re.compile(r"取件码\s*[:：]?\s*([A-Z]?[0-9]{3,8})(?![A-Z0-9])")
# 「取件码：A-3-1234」「取件码 8888#12」这类带字母/短横线的写法
PICKUP_LABEL = re.compile(r"取件码\s*[:：]?\s*([A-Z0-9][A-Z0-9-]{2,23})(?![A-Z0-9])")
# 面单条码本身，例如 SF2026110101
TRACKING_CODE = re.compile(r"(?<![A-Z0-9])([A-Z]{1,4}[0-9]{6,20})(?![A-Z0-9])")
# 只截取到孤零零的数字时（图里只写了取件码），当作兜底候选
BARE_CODE = re.compile(r"(?<![A-Z0-9])([0-9]{3,8})(?![A-Z0-9])")
MAX_IMAGE_BYTES = 24 * 1024 * 1024
# 超过这个像素数才认为图片异常（普通手机照片 1200 万像素左右，正常放行）
MAX_PIXELS = 120_000_000
# 识别前统一缩到这个尺寸以内，兼顾速度与精度
OCR_SIDE = 2400


def candidates_from_text(lines, shelves):
    found = {}

    def remember(code, shelf, level, suffix, confidence):
        previous = found.get(code)
        if previous is None or confidence > previous["confidence"]:
            found[code] = {
                "code": code,
                "shelf": shelf if shelf in shelves else "",
                "level": level,
                "suffix": suffix,
                "needs_shelf": shelf not in shelves,
                "confidence": confidence,
            }

    for raw, confidence in lines:
        text = unicodedata.normalize("NFKC", raw).upper()
        for shelf, level, suffix in SHELF_CODE.findall(text):
            remember(f"{shelf}-{level}-{suffix}", shelf, level, suffix, confidence)
        for code in PICKUP_CODE.findall(text):
            remember(code, "", "", "", confidence)
        for code in PICKUP_LABEL.findall(text):
            parts = [part for part in re.split(r"[-‐–—·]", code) if part]
            if len(parts) == 3 and re.fullmatch(r"[A-Z][0-9]{1,3}", parts[0]) \
                    and re.fullmatch(r"[0-9]{1,2}", parts[1]) and re.fullmatch(r"[0-9]{4}", parts[2]):
                remember(f"{parts[0]}-{parts[1]}-{parts[2]}", parts[0], parts[1], parts[2], confidence)
            else:
                remember(code, "", "", "", confidence)
        for code in TRACKING_CODE.findall(text):
            remember(code, "", "", "", confidence)
    if not found:
        # 图里只有一个孤零零的数字（很多驿站的通知只写取件码），按弱候选兜底
        for raw, confidence in lines:
            text = unicodedata.normalize("NFKC", raw).upper()
            for code in BARE_CODE.findall(text):
                if code not in found:
                    remember(code, "", "", "", round(confidence * 0.6, 3))
    ordered = sorted(found.values(), key=lambda item: item["confidence"], reverse=True)
    # 已经带了货架/层信息的优先，其次是纯条码
    ordered.sort(key=lambda item: 0 if item["needs_shelf"] is False else 1)
    return ordered


class ScreenshotReader:
    def __init__(self):
        self.engine = None
        self.lock = Lock()

    def read(self, payload):
        try:
            with Image.open(BytesIO(payload), formats=["PNG", "JPEG", "WEBP"]) as source:
                if source.width * source.height > MAX_PIXELS:
                    raise ValueError("图片尺寸过大，请裁剪取件通知后再试。")
                # 手机原图动辄上千万像素，先按 JPEG 的 DCT 缩放快速降采样，再转 RGB
                source.draft("RGB", (OCR_SIDE, OCR_SIDE))
                image = ImageOps.exif_transpose(source).convert("RGB")
        except (UnidentifiedImageError, OSError, Image.DecompressionBombError) as error:
            raise ValueError("请上传可打开的 JPG、PNG 或 WebP 图片。") from error
        image.thumbnail((OCR_SIDE, OCR_SIDE))
        try:
            import numpy as np
            with self.lock:
                if self.engine is None:
                    self.engine = self._load_engine()
                return self._recognize(np.asarray(image))
        except Exception as error:
            raise RuntimeError("截图识别暂不可用，请手动录入货号。") from error

    @staticmethod
    def _load_engine():
        from rapidocr import RapidOCR
        return RapidOCR()

    def _recognize(self, rgb):
        result = self.engine(rgb[:, :, ::-1].copy())
        return [(text, round(float(score), 3)) for text, score in zip(result.txts or (), result.scores or ())]
