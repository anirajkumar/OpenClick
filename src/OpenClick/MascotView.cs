// The mascot in whichever style is chosen, with its mood and its hops.
using System;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace OpenClick;

public sealed class MascotView : UserControl
{
    private bool? threeD;
    private string mood = "idle";

    public MascotView() => Use(false);

    public void Use(bool use3D)
    {
        if (threeD == use3D) return;
        threeD = use3D;
        Content = use3D ? new Mascot3D() : new Mascot();
        Apply();
    }

    public string Mood
    {
        get => mood;
        set { if (mood == value) return; mood = value; Apply(); }
    }

    private void Apply()
    {
        if (Content is Mascot3D solid) solid.Mood = mood;
        if (Content is not Mascot flat) return;
        if (mood == "happy") flat.Happy(); else if (mood == "sad") flat.Sad(); else flat.Calm();
    }

    /// Three hops, to catch your eye.
    public void Jump()
    {
        var up = new TranslateTransform();
        RenderTransform = up;
        up.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(0, -28, TimeSpan.FromMilliseconds(220))
        { AutoReverse = true, RepeatBehavior = new RepeatBehavior(3) });
    }
}
