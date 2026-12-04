// Proves that `odin test` runs. Phase 1 adds the PBKDF2 and CBC test vectors here.
package tests

import "core:testing"

@(test)
harness_runs :: proc(t: ^testing.T) {
	testing.expect_value(t, 1 + 1, 2)
}
