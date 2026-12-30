package clouddrive

// The cipher 115's programs speak with its download service. After
// github.com/SheltonZhu/115driver v1.3.5, pkg/crypto/m115. Its LICENSE:
//
// **SPECIAL NOTICE - POLICY STATEMENT**
//
// While this software is licensed under MIT License (see below), I, SheltonZhu,
// the copyright holder, explicitly oppose and refuse use of this software by:
//
// - **AlistGo organization** (the official Alist maintainers)
// - **Any entity controlled by or controlling AlistGo**
//
// **Reason:** Alist's commercialization plans include collecting user hardware data (CPU, GPU,
// memory, storage) without transparent consent. This practice violates user privacy and
// principles of open-source software. See: https://github.com/AlistGo/alist/issues/9142
//
// I understand that under the MIT License below, I cannot legally prevent the use of this
// software. However, this notice serves as my explicit opposition to AlistGo's use of my work.
//
// **I strongly advise against using 115driver in the official Alist maintained by AlistGo.**
//
// **Note: This opposition does NOT apply to:**
// - Community-maintained forks (e.g., OpenList)
// - Other commercial users and organizations
// - Any entity that respects user privacy and open-source principles
//
// ---
//
// MIT License
//
// Copyright (c) 2022-2024 SheltonZhu
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

import (
	"crypto/rand"
	"encoding/base64"
	"errors"
	"math/big"
	"slices"
)

type m115Key [16]byte

func newM115Key() (k m115Key) {
	_, _ = rand.Read(k[:])
	return k
}

// m115Mod is the service's public key; tests put one of their own there.
var (
	m115Mod, _ = new(big.Int).SetString(
		"8686980c0f5a24c4b9d43020cd2c22703ff3f450756529058b1cf88f09b86021"+
			"36477198a6e2683149659bd122c33592fdb5ad47944ad1ea4d36c6b172aad633"+
			"8c3bb6ac6227502d010993ac967d1aef00f0c8e038de2e4d3bc2ec368af2e9f1"+
			"0a6f1eda4f7262f136420c07c331b871bf139f74f3010e3c4fe57df3afb71683", 16)
	m115Exp = big.NewInt(0x10001)
)

var (
	m115Seed = []byte{
		0xf0, 0xe5, 0x69, 0xae, 0xbf, 0xdc, 0xbf, 0x8a, 0x1a, 0x45, 0xe8, 0xbe, 0x7d, 0xa6, 0x73, 0xb8,
		0xde, 0x8f, 0xe7, 0xc4, 0x45, 0xda, 0x86, 0xc4, 0x9b, 0x64, 0x8b, 0x14, 0x6a, 0xb4, 0xf1, 0xaa,
		0x38, 0x01, 0x35, 0x9e, 0x26, 0x69, 0x2c, 0x86, 0x00, 0x6b, 0x4f, 0xa5, 0x36, 0x34, 0x62, 0xa6,
		0x2a, 0x96, 0x68, 0x18, 0xf2, 0x4a, 0xfd, 0xbd, 0x6b, 0x97, 0x8f, 0x4d, 0x8f, 0x89, 0x13, 0xb7,
		0x6c, 0x8e, 0x93, 0xed, 0x0e, 0x0d, 0x48, 0x3e, 0xd7, 0x2f, 0x88, 0xd8, 0xfe, 0xfe, 0x7e, 0x86,
		0x50, 0x95, 0x4f, 0xd1, 0xeb, 0x83, 0x26, 0x34, 0xdb, 0x66, 0x7b, 0x9c, 0x7e, 0x9d, 0x7a, 0x81,
		0x32, 0xea, 0xb6, 0x33, 0xde, 0x3a, 0xa9, 0x59, 0x34, 0x66, 0x3b, 0xaa, 0xba, 0x81, 0x60, 0x48,
		0xb9, 0xd5, 0x81, 0x9c, 0xf8, 0x6c, 0x84, 0x77, 0xff, 0x54, 0x78, 0x26, 0x5f, 0xbe, 0xe8, 0x1e,
		0x36, 0x9f, 0x34, 0x80, 0x5c, 0x45, 0x2c, 0x9b, 0x76, 0xd5, 0x1b, 0x8f, 0xcc, 0xc3, 0xb8, 0xf5,
	}
	m115Client = []byte{0x78, 0x06, 0xad, 0x4c, 0x33, 0x86, 0x5d, 0x18, 0x4c, 0x01, 0x3f, 0x46}
)

func m115Derive(seed []byte, n int) []byte {
	key := make([]byte, n)
	for i := range key {
		key[i] = seed[i] + m115Seed[n*i]
		key[i] ^= m115Seed[n*(n-i-1)]
	}
	return key
}

func m115Xor(data, key []byte) {
	odd := len(data) % 4
	for i := range data {
		if i < odd {
			data[i] ^= key[i%len(key)]
		} else {
			data[i] ^= key[(i-odd)%len(key)]
		}
	}
}

// m115Encode packs what is sent.
func m115Encode(in []byte, key m115Key) string {
	buf := append(slices.Clone(key[:]), in...)
	body := buf[16:]
	m115Xor(body, m115Derive(key[:], 4))
	slices.Reverse(body)
	m115Xor(body, m115Client)
	size := m115Mod.BitLen() / 8
	var out []byte
	for part := range slices.Chunk(buf, size-11) {
		block := make([]byte, size)
		block[1] = 2
		pad := block[2 : size-len(part)-1]
		_, _ = rand.Read(pad)
		for i := range pad {
			pad[i] = pad[i]%0xff + 1
		}
		copy(block[size-len(part):], part)
		out = append(out, new(big.Int).Exp(new(big.Int).SetBytes(block), m115Exp, m115Mod).FillBytes(make([]byte, size))...)
	}
	return base64.StdEncoding.EncodeToString(out)
}

// m115Decode opens what came back.
func m115Decode(in string, key m115Key) ([]byte, error) {
	data, err := base64.StdEncoding.DecodeString(in)
	if err != nil {
		return nil, err
	}
	size := m115Mod.BitLen() / 8
	var out []byte
	for part := range slices.Chunk(data, size) {
		plain := new(big.Int).Exp(new(big.Int).SetBytes(part), m115Exp, m115Mod).Bytes()
		for i, b := range plain {
			if b == 0 && i != 0 {
				out = append(out, plain[i+1:]...)
				break
			}
		}
	}
	if len(out) < 16 {
		return nil, errors.New("unreadable answer")
	}
	body := out[16:]
	m115Xor(body, m115Derive(out[:16], 12))
	slices.Reverse(body)
	m115Xor(body, m115Derive(key[:], 4))
	return body, nil
}
