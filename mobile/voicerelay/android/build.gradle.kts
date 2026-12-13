allprojects {
    repositories {
        google()
        mavenCentral()
    }
    // Flutter 引擎构件仓库只托管 io.flutter.* / com.google.* 之类的引擎产物，
    // 不含任何 androidx 构件。若不限定来源，Gradle 解析 androidx.test:runner
    // 这类动态版本时会去该仓库取 maven-metadata.xml；国内镜像偶发 5xx 时
    // Gradle 会直接中止整个构建（而不是跳过该仓库），导致集成测试无法编译。
    repositories.configureEach {
        if (this is MavenArtifactRepository && url.toString().contains("download.flutter.io")) {
            content { excludeGroupByRegex("androidx\\..*") }
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
