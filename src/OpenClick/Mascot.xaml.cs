namespace OpenClick;

public partial class Mascot : System.Windows.Controls.UserControl
{
    public Mascot() => InitializeComponent();

    public void Sad() => Mouth.Data = System.Windows.Media.Geometry.Parse("M55,101 Q65,89 75,101");
}
