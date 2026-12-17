namespace OpenClick;

public partial class Mascot : System.Windows.Controls.UserControl
{
    public Mascot() => InitializeComponent();

    public void Happy() => Mouth.Data = System.Windows.Media.Geometry.Parse("M49,91 Q65,116 81,91");
    public void Calm() => Mouth.Data = System.Windows.Media.Geometry.Parse("M55,93 Q65,106 75,93");

    /// Three hops, to catch your eye.
    public void Jump()
    {
        var up = new System.Windows.Media.TranslateTransform();
        RenderTransform = up;
        up.BeginAnimation(System.Windows.Media.TranslateTransform.YProperty, new System.Windows.Media.Animation.DoubleAnimation(0, -28, System.TimeSpan.FromMilliseconds(220))
        { AutoReverse = true, RepeatBehavior = new System.Windows.Media.Animation.RepeatBehavior(3) });
    }

    public void Sad() => Mouth.Data = System.Windows.Media.Geometry.Parse("M55,101 Q65,89 75,101");
}
