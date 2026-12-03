@{
    Version = '4.1.0-rc.1'
    Items = @(
        @{ Id='readiness'; Name='Readiness'; Route='Readiness'; Input='None'; Seconds=45; Description='Check permissions and evidence sources.' }
        @{ Id='package'; Name='Engine verification'; Route='Package'; Input='None'; Seconds=45; Description='Verify the installed LSDR package and signatures.' }
    )
}
