extends RefCounted


# Decodes PNG, JPG, WebP or BMP bytes into img regardless of the extension.
static func decode_image_bytes(img: Image, bytes: PackedByteArray, ext: String) -> bool:
	var order: Array = ["png", "jpg", "webp", "bmp"]
	var first := "jpg" if ext.to_lower() == "jpeg" else ext.to_lower()
	if first in order:
		order.erase(first)
		order.push_front(first)
	for e: String in order:
		var err := ERR_FILE_UNRECOGNIZED
		match e:
			"png": err = img.load_png_from_buffer(bytes)
			"jpg": err = img.load_jpg_from_buffer(bytes)
			"webp": err = img.load_webp_from_buffer(bytes)
			"bmp": err = img.load_bmp_from_buffer(bytes)
		if err == OK and not img.is_empty():
			return true
	return false
