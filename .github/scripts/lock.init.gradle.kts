// Lists the libraries that end up in the APK, for the check against the OSV database:
//   ./gradlew -I ../.github/scripts/lock.init.gradle.kts :app:dependencies \
//       --configuration releaseRuntimeClasspath --write-locks
// Only this call uses the list. The build itself has no lock file, so a new Flutter does not break it.
allprojects {
    if (path == ":app") {
        configurations.matching { it.name == "releaseRuntimeClasspath" }.configureEach {
            resolutionStrategy.activateDependencyLocking()
        }
        dependencyLocking { lockFile.set(file("$rootDir/../build/gradle.lockfile")) }
    }
}
