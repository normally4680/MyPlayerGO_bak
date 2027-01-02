package phonelink

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"testing"
	"time"
)

// A television of pretence, to look at its pages in a browser: DEMO=zh-CN, its
// two addresses go to DEMO_OUT.
func TestDemo(t *testing.T) {
	if os.Getenv("DEMO") == "" {
		t.Skip("only to look at")
	}
	type m = map[string]any
	srv := []m{{"id": "a", "name": "家里的 NAS", "protocol": "SMB", "canHold": true}, {"id": "b", "name": "Jellyfin", "protocol": "Jellyfin"}}
	s := lab(t, func(_ context.Context, op string, in json.RawMessage) (any, error) {
		var q struct {
			Server               struct{ Host, Protocol, Password, Path string }
			Chosen               bool
			Path, Password, Mode string
		}
		_ = json.Unmarshal(in, &q)
		switch op {
		case "hello":
			return m{"v": 1, "name": "客厅 Apple TV", "lang": os.Getenv("DEMO"), "servers": srv, "account": ""}, nil
		case "add":
			time.Sleep(300 * time.Millisecond)
			if q.Server.Password == "wrong" {
				return m{"ok": false, "message": "用户名或密码不对", "detail": "401 Unauthorized"}, nil
			}
			if q.Server.Protocol == "SMB" && !q.Chosen {
				return m{"shares": []string{"media", "homes", "电影"}}, nil
			}
			srv = append(srv, m{"id": "c", "name": q.Server.Host, "protocol": q.Server.Protocol, "canHold": true})
			return m{"ok": true, "id": "c", "name": q.Server.Host}, nil
		case "look":
			if q.Path == "/" {
				return m{"path": "/", "folders": []m{{"name": "MyPlayerGO", "path": "/MyPlayerGO"}, {"name": "电影", "path": "/电影"}}, "accounts": []m{}}, nil
			}
			return m{"path": q.Path, "folders": []m{}, "accounts": []m{{"id": "x1", "username": "anna", "name": "Anna", "hasPassword": true}}}, nil
		case "signin":
			if q.Password != "geheim" {
				return nil, errors.New("账户密码不对")
			}
			if q.Mode == "" {
				return m{"ask": true}, nil
			}
			return m{"name": "Anna"}, nil
		}
		return nil, errors.New("?")
	})
	dir := t.TempDir()
	b, _ := os.ReadFile(os.Getenv("DEMO_PIC"))
	_ = os.WriteFile(dir+"/1.jpg", b, 0o600)
	_ = os.WriteFile(os.Getenv("DEMO_OUT"), []byte(s.Setup()+"\n"+s.Shots(dir)), 0o600)
	time.Sleep(50 * time.Second)
}
