package phone

// OpenForTest also takes a relay on the same computer.
func OpenForTest(address, secret string) (*Link, error) { return open(address, secret, true) }
