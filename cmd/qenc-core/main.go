// Command qenc-core is built with -buildmode=c-archive and linked into the
// Windows, macOS and iOS applications. See qenc_core.h for the C interface.
//
// Every function that returns char* returns "CODE" or "OK\nvalue[\nvalue...]"
// in UTF-8. The caller releases it with qenc_free.
package main

/*
#include <stdint.h>
#include <stdlib.h>
*/
import "C"

import (
	"strings"
	"sync"
	"unsafe"

	"qenc.local/public/internal/bridge"
)

var (
	mu    sync.Mutex
	next  uint64
	tasks = map[uint64]*bridge.Task{}
)

func task(h C.uint64_t) *bridge.Task {
	mu.Lock()
	defer mu.Unlock()
	return tasks[uint64(h)]
}

// reply runs one operation. A Go panic must never unwind into C callers.
func reply(op func() ([]string, error)) (out *C.char) {
	defer func() {
		if recover() != nil {
			out = C.CString("IO_ERROR")
		}
	}()
	values, err := op()
	if err != nil {
		return C.CString(err.Error())
	}
	return C.CString(strings.Join(append([]string{"OK"}, values...), "\n"))
}

func withTask(h C.uint64_t, op func(*bridge.Task) ([]string, error)) *C.char {
	t := task(h)
	if t == nil {
		return C.CString("IO_ERROR")
	}
	return reply(func() ([]string, error) { return op(t) })
}

//export qenc_free
func qenc_free(s *C.char) { C.free(unsafe.Pointer(s)) }

//export qenc_task_new
func qenc_task_new() C.uint64_t {
	mu.Lock()
	defer mu.Unlock()
	next++
	tasks[next] = bridge.NewTask()
	return C.uint64_t(next)
}

//export qenc_task_free
func qenc_task_free(h C.uint64_t) {
	mu.Lock()
	defer mu.Unlock()
	delete(tasks, uint64(h))
}

//export qenc_task_cancel
func qenc_task_cancel(h C.uint64_t) {
	if t := task(h); t != nil {
		t.Cancel()
	}
}

//export qenc_task_progress
func qenc_task_progress(h C.uint64_t, done, total *C.int64_t) {
	if t := task(h); t != nil {
		d, n := t.Progress()
		*done, *total = C.int64_t(d), C.int64_t(n)
	}
}

//export qenc_public_info
func qenc_public_info(path *C.char) *C.char {
	p := C.GoString(path)
	return reply(func() ([]string, error) {
		fingerprint, err := bridge.PublicFingerprint(p)
		if err != nil {
			return nil, err
		}
		ids, err := bridge.PublicKeyIDs(p)
		return append([]string{fingerprint}, ids...), err
	})
}

//export qenc_private_info
func qenc_private_info(path *C.char) *C.char {
	p := C.GoString(path)
	return reply(func() ([]string, error) {
		id, err := bridge.PrivateKeyID(p)
		return []string{id}, err
	})
}

//export qenc_cipher_info
func qenc_cipher_info(path *C.char) *C.char {
	p := C.GoString(path)
	return reply(func() ([]string, error) {
		fingerprint, ids, err := bridge.CipherKeyIDs(p)
		return append([]string{fingerprint}, ids...), err
	})
}

//export qenc_workspace
func qenc_workspace(parent *C.char) *C.char {
	p := C.GoString(parent)
	return reply(func() ([]string, error) {
		dir, err := bridge.CreateWorkspace(p)
		return []string{dir}, err
	})
}

//export qenc_make_dirs
func qenc_make_dirs(path *C.char) *C.char {
	p := C.GoString(path)
	return reply(func() ([]string, error) { return nil, bridge.MakeDirectories(p) })
}

//export qenc_generate
func qenc_generate(h C.uint64_t, parent *C.char) *C.char {
	p := C.GoString(parent)
	return withTask(h, func(t *bridge.Task) ([]string, error) {
		dir, err := t.GenerateKeys(p)
		return []string{dir}, err
	})
}

//export qenc_encrypt
func qenc_encrypt(h C.uint64_t, source, target, public *C.char) *C.char {
	s, d, p := C.GoString(source), C.GoString(target), C.GoString(public)
	return withTask(h, func(t *bridge.Task) ([]string, error) { return nil, t.EncryptFile(s, d, p) })
}

//export qenc_decrypt
func qenc_decrypt(h C.uint64_t, source, target, keyA, keyB, keyC *C.char) *C.char {
	s, d := C.GoString(source), C.GoString(target)
	a, b, c := C.GoString(keyA), C.GoString(keyB), C.GoString(keyC)
	return withTask(h, func(t *bridge.Task) ([]string, error) { return nil, t.DecryptFile(s, d, a, b, c) })
}

//export qenc_publish
func qenc_publish(h C.uint64_t, source, target *C.char) *C.char {
	s, d := C.GoString(source), C.GoString(target)
	return withTask(h, func(t *bridge.Task) ([]string, error) { return nil, t.PublishFile(s, d) })
}

func main() {}
