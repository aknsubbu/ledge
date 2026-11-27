enum RepoFixtures {
    static let clean = """
    # branch.oid 1111111111111111111111111111111111111111
    # branch.head main
    # branch.upstream origin/main
    # branch.ab +0 -0
    """
    static let mixed = """
    # branch.oid 1111111111111111111111111111111111111111
    # branch.head feature/x
    # branch.upstream origin/feature/x
    # branch.ab +0 -0
    1 .M N... 100644 100644 100644 aaaa bbbb Sources/a.swift
    2 R. N... 100644 100644 100644 aaaa bbbb R100 new.txt\told.txt
    u UU N... 100644 100644 100644 100644 aaaa bbbb cccc conflict.txt
    ? untracked.txt
    ! ignored.log
    """
    static let aheadBehind = """
    # branch.oid 1111111111111111111111111111111111111111
    # branch.head main
    # branch.upstream origin/main
    # branch.ab +3 -1
    """
    static let detached = """
    # branch.oid 1111111111111111111111111111111111111111
    # branch.head (detached)
    """
    static let noUpstream = """
    # branch.oid 1111111111111111111111111111111111111111
    # branch.head topic
    """
    static let initial = """
    # branch.oid (initial)
    # branch.head main
    """
    static let goneUpstream = """
    # branch.oid 1111111111111111111111111111111111111111
    # branch.head main
    # branch.upstream origin/main
    """
    static let dirty = """
    # branch.oid 1111111111111111111111111111111111111111
    # branch.head main
    # branch.upstream origin/main
    # branch.ab +0 -0
    ? new.txt
    """
}
