package vfs

import (
	"fmt"
	"net/url"
	"path/filepath"
	"runtime"
	"strings"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
)

// StrmMaxBytes bounds how much of a .strm file we read into memory.
const StrmMaxBytes = 64 << 10

// IsStrmFile reports whether name (a local path, a remote VFS address, or a
// gateway URL naming its file in path=/target=) ends with .strm.
func IsStrmFile(name string) bool {
	return mediaExt(name) == ".strm"
}

var strmStreamSchemes = map[string]bool{
	"http":  true,
	"https": true,
	"rtsp":  true,
	"rtsps": true,
	"rtmp":  true,
	"rtmps": true,
	"mms":   true,
	"mmsh":  true,
	"mmst":  true,
	"udp":   true,
	"rtp":   true,
}

// ParseStrmContent extracts the playable target URL (or local path when
// baseLocalDir is non-empty) and optional HTTP headers from a .strm file.
//
// Remote .strm files (baseLocalDir == "") may only target safe network stream
// schemes so an untrusted share cannot point mpv at local files or unsafe
// pseudo-protocols (such as av:// or edl://).
func ParseStrmContent(data []byte, baseLocalDir string) (StrmTarget, error) {
	if len(data) > StrmMaxBytes {
		return StrmTarget{}, &UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmTooLarge")}
	}
	if len(data) == 0 {
		return StrmTarget{}, &UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmEmpty")}
	}
	if !looksText(data) {
		return StrmTarget{}, &UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmNotText")}
	}

	text := strings.TrimPrefix(string(data), "\ufeff")
	var target StrmTarget
	var raw string
	for _, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "#") {
			parseVlcOpt(line, &target)
			continue
		}
		raw = line
		break
	}
	if raw == "" {
		return StrmTarget{}, &UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmEmpty")}
	}

	rawURL, pipeOpts := splitKodiPipe(raw)
	if pipeOpts != "" {
		applyKodiPipeOpts(pipeOpts, &target)
	}
	if rawURL == "" {
		return StrmTarget{}, &UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmEmpty")}
	}

	if scheme, ok := urlScheme(rawURL); ok {
		if strmStreamSchemes[scheme] {
			norm := encodeRawStrmURL(rawURL)
			u, err := url.Parse(norm)
			if err != nil || u.Host == "" {
				return StrmTarget{}, &UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.badAddress")}
			}
			target.URL = norm
			return target, nil
		}
		if scheme == "file" && baseLocalDir != "" {
			localPath, err := parseFileURL(rawURL)
			if err != nil {
				return StrmTarget{}, &UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.badAddress")}
			}
			target.URL = localPath
			target.LocalPath = true
			return target, nil
		}
		return StrmTarget{}, &UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmUnsupported")}
	}

	if baseLocalDir == "" {
		return StrmTarget{}, &UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmText")}
	}
	// Reject HTML/markup or malformed text masquerading as a relative path.
	if strings.ContainsAny(rawURL, "<>\"\r\n") {
		return StrmTarget{}, &UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmText")}
	}
	target.URL = resolveLocalTarget(rawURL, baseLocalDir)
	target.LocalPath = true
	return target, nil
}

func parseVlcOpt(line string, t *StrmTarget) {
	const prefix = "#extvlcopt:"
	low := strings.ToLower(line)
	if !strings.HasPrefix(low, prefix) {
		return
	}
	kv := strings.TrimSpace(line[len(prefix):])
	k, v, ok := strings.Cut(kv, "=")
	if !ok {
		return
	}
	v = strings.TrimSpace(v)
	switch strings.ToLower(strings.TrimSpace(k)) {
	case "http-user-agent":
		if v != "" {
			t.UserAgent = v
		}
	case "http-referrer", "http-referer":
		if v != "" {
			t.Referrer = v
		}
	}
}

// splitKodiPipe separates a Kodi-style "<url>|Key=Val&..." header suffix.
func splitKodiPipe(s string) (string, string) {
	left, right, ok := strings.Cut(s, "|")
	if !ok || !strings.Contains(right, "=") {
		return s, ""
	}
	return strings.TrimSpace(left), strings.TrimSpace(right)
}

func applyKodiPipeOpts(opts string, t *StrmTarget) {
	for _, pair := range strings.Split(opts, "&") {
		k, v, ok := strings.Cut(pair, "=")
		if !ok {
			continue
		}
		if decoded, err := url.QueryUnescape(strings.TrimSpace(v)); err == nil {
			v = decoded
		} else {
			v = strings.TrimSpace(v)
		}
		switch strings.ToLower(strings.TrimSpace(k)) {
		case "user-agent":
			if v != "" {
				t.UserAgent = v
			}
		case "referer", "referrer":
			if v != "" {
				t.Referrer = v
			}
		}
	}
}

// urlScheme extracts a lowercase RFC 3986 scheme before "://", avoiding false
// positives on Windows drive paths like "C:\foo".
func urlScheme(s string) (string, bool) {
	i := strings.Index(s, "://")
	if i <= 0 {
		return "", false
	}
	scheme := s[:i]
	for j := 0; j < len(scheme); j++ {
		c := scheme[j]
		isLetter := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
		isRest := isLetter || (c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.'
		if (j == 0 && !isLetter) || !isRest {
			return "", false
		}
	}
	return strings.ToLower(scheme), true
}

func isHexByte(b byte) bool {
	return (b >= '0' && b <= '9') || (b >= 'a' && b <= 'f') || (b >= 'A' && b <= 'F')
}

// encodeRawStrmURL percent-encodes raw spaces, non-ASCII UTF-8 bytes and
// unsafe characters while keeping existing %XX escapes and query signatures
// untouched.
func encodeRawStrmURL(raw string) string {
	var b strings.Builder
	b.Grow(len(raw))
	for i := 0; i < len(raw); i++ {
		c := raw[i]
		switch {
		case c == '%':
			if i+2 < len(raw) && isHexByte(raw[i+1]) && isHexByte(raw[i+2]) {
				b.WriteByte(c)
			} else {
				b.WriteString("%25")
			}
		case c <= 0x20 || c >= 0x7f || strings.IndexByte("<>\"{}|\\^`", c) >= 0:
			fmt.Fprintf(&b, "%%%02X", c)
		default:
			b.WriteByte(c)
		}
	}
	return b.String()
}

func parseFileURL(raw string) (string, error) {
	u, err := url.Parse(encodeRawStrmURL(raw))
	if err != nil {
		return "", err
	}
	// url.Parse already decoded the path. A remaining %20 can be literal filename text.
	p := u.Path
	if u.Host != "" && !strings.EqualFold(u.Host, "localhost") {
		if runtime.GOOS == "windows" {
			return filepath.Clean(`\\` + u.Host + filepath.FromSlash(p)), nil
		}
		return filepath.Clean("//" + u.Host + p), nil
	}
	// Strip leading slash before Windows drive letter: "/D:/foo" -> "D:/foo".
	if len(p) >= 3 && p[0] == '/' && isASCIILetter(p[1]) && p[2] == ':' {
		p = p[1:]
	}
	if p == "" {
		return "", fmt.Errorf("empty file URL")
	}
	return filepath.Clean(filepath.FromSlash(p)), nil
}

func isASCIILetter(c byte) bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

func isWindowsDriveOrUNC(p string) bool {
	if len(p) >= 3 && isASCIILetter(p[0]) && p[1] == ':' && (p[2] == '\\' || p[2] == '/') {
		return true
	}
	return strings.HasPrefix(p, `\\`)
}

func resolveLocalTarget(raw, baseLocalDir string) string {
	if filepath.IsAbs(raw) || isWindowsDriveOrUNC(raw) {
		return filepath.Clean(raw)
	}
	return filepath.Clean(filepath.Join(baseLocalDir, raw))
}
