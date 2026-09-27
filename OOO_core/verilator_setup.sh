# Fix for verilator's FindBin $RealBin issue
fix_verilator_findbin() {
    mkdir -p ~/perl5/lib
    cat > ~/perl5/lib/FindBin.pm << 'EOF'
package FindBin;
use strict;
use Cwd qw(realpath);
use File::Basename;

our $Bin        = dirname(realpath($0));
our $RealBin    = $Bin;
our $Script     = basename($0);
our $RealScript = $Script;

sub import {
    my $pkg     = shift;
    my $callpkg = caller;
    no strict 'refs';
    for my $sym (@_) {
        (my $var = $sym) =~ s/^\$//;
        *{"${callpkg}::${var}"} = \${"FindBin::${var}"};
    }
}

1;
EOF
    export PERL5LIB=~/perl5/lib:$PERL5LIB
    echo "FindBin fix applied."
}

fix_verilator_findbin
export PERL5LIB=~/perl5/lib:$PERL5LIB