package store

import (
	"fmt"
	"testing"
)

func TestVrMemoryLimit(t *testing.T) {
	st := State{VrMemory: map[string]VrSavedMode{}}
	for i := range vrMemoryMax {
		st.VrMemory[fmt.Sprint("f", i)] = VrSavedMode{Geometry: "180", At: int64(1000 + i)}
	}
	before := st.VrMemory
	st.SetVrMemory("new", &VrSavedMode{Geometry: "360"})
	if len(st.VrMemory) != vrMemoryMax || st.VrMemory["new"].At == 0 {
		t.Fatalf("%d entries, %+v", len(st.VrMemory), st.VrMemory["new"])
	}
	if _, ok := st.VrMemory["f0"]; ok {
		t.Fatal("the oldest is still there")
	}
	if _, ok := st.VrMemory["f1"]; !ok {
		t.Fatal("more than the oldest went")
	}
	if len(before) != vrMemoryMax || before["f0"].At != 1000 {
		t.Fatal("a snapshot's map was changed")
	}
	st.SetVrMemory("f1", &VrSavedMode{Geometry: "360"}) // chosen again: the newest
	st.SetVrMemory("new2", &VrSavedMode{Geometry: "360"})
	if _, ok := st.VrMemory["f1"]; !ok {
		t.Fatal("a renewed one went")
	}
	if _, ok := st.VrMemory["f2"]; ok {
		t.Fatal("the oldest is still there")
	}
	st.SetVrMemory("new", nil)
	if _, ok := st.VrMemory["new"]; ok {
		t.Fatal("not forgotten")
	}
}
