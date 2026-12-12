import ArgumentParser

struct JobOptions: ParsableArguments {
    @OptionGroup var location: LocationOptions
    @Argument(help: "Job ID within the selected project and region.") var job: String

    var name: String { "\(location.parent)/jobs/\(job)" }

    func validate() throws {
        try location.validate()
        try LocationOptions.validateComponent(job, label: "job")
    }
}
