data class Version(val name: String, val code: Int)

// Reserve the last digit for ABI variants. Never reuse the legacy alpha codes.
val currentVersion = Version("1.0.0", 200_000_200)
