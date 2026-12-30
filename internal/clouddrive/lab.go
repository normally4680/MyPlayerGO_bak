package clouddrive

import (
	"crypto/rsa"
	"encoding/base64"
	"io"
	"math/big"
	"net/http"
	"slices"
	"time"
)

// UseLab sends everything to a pretended service at base (127.0.0.1) instead
// of the drives' own: tests of the app, see ios/testlab/cmd/drivelab.
func UseLab(base string) {
	for id, s := range quarkSites {
		at := base + "/" + id
		s.api, s.uop, s.account, s.page = at+"/1/clouddrive", at, at+"/account/info", at+"/login"
	}
	for id, s := range xbaseSites {
		s.accounts, s.files = base+"/"+id, base+"/"+id+"/drive/v1/files"
	}
	baiduAt.api, baiduAt.tokens = base+"/baidu", base+"/baidu"
	aliyunAt.api, aliyunAt.tokens, aliyunAt.page = base+"/aliyun", base+"/aliyun", base+"/aliyun/page"
	tianyiAt.api, pan123At.api, pan123At.login = base+"/tianyi", base+"/pan123/b/api", base+"/pan123/login"
	at := base + "/115"
	pan115At = pan115Site{files: at + "/files", link: at + "/downurl", qr: at, passport: at}
	// The lab has a key of its own, a new one at every start.
	if resp, err := (&http.Client{Timeout: 2 * time.Second}).Get(at + "/key"); err == nil {
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<10))
		resp.Body.Close()
		if n, ok := new(big.Int).SetString(string(b), 16); ok && n.BitLen() == 1024 {
			m115Mod = n
		}
	}
	HandHost = "127.0.0.1"
}

// Lab115 is the other end of 115's cipher, for the tests and the lab.
type Lab115 struct{ Key *rsa.PrivateKey }

// Open reads what a program sent, and the key for the answer.
func (b Lab115) Open(s string) (text []byte, key m115Key) {
	data, _ := base64.StdEncoding.DecodeString(s)
	size := b.Key.N.BitLen() / 8
	var all []byte
	for part := range slices.Chunk(data, size) {
		p := new(big.Int).Exp(new(big.Int).SetBytes(part), b.Key.D, b.Key.N).FillBytes(make([]byte, size))
		all = append(all, p[2+slices.Index(p[2:], 0)+1:]...)
	}
	copy(key[:], all)
	body := all[16:]
	m115Xor(body, m115Client)
	slices.Reverse(body)
	m115Xor(body, m115Derive(key[:], 4))
	return body, key
}

// Seal packs an answer.
func (b Lab115) Seal(text []byte, key m115Key) string {
	seed := newM115Key()
	body := slices.Clone(text)
	m115Xor(body, m115Derive(key[:], 4))
	slices.Reverse(body)
	m115Xor(body, m115Derive(seed[:], 12))
	size := b.Key.N.BitLen() / 8
	var out []byte
	for part := range slices.Chunk(append(seed[:], body...), size-11) {
		block := slices.Repeat([]byte{0xff}, size)
		block[0], block[1], block[size-len(part)-1] = 0, 1, 0
		copy(block[size-len(part):], part)
		out = append(out, new(big.Int).Exp(new(big.Int).SetBytes(block), b.Key.D, b.Key.N).FillBytes(make([]byte, size))...)
	}
	return base64.StdEncoding.EncodeToString(out)
}
