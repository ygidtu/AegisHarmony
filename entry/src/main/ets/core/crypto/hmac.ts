// 摘要/HMAC 算法名类型（对齐 Android 使用 HmacSHA1/256/512）。
// MD5 仅 MOTP 走裸摘要，不经 HMAC，故不在 HashAlg 内。

export type HashAlg = 'SHA1' | 'SHA256' | 'SHA512';
