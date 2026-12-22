using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;

namespace SmartZip.Settings
{
    /// <summary>
    /// Clips a DataGrid's column-headers presenter so only its top-left and top-right
    /// corners are rounded (6px, matching the card/list style). The bottom edge stays
    /// square to meet the table body; the clipped corners reveal the card background
    /// behind the header. Default header template, column widths, scrolling and header
    /// interaction are left untouched.
    /// </summary>
    internal static class DataGridHeaderRounding
    {
        internal const double Radius = 6;

        internal static void Attach(DataGrid table, double radius = Radius)
        {
            if (table == null)
                return;
            FrameworkElement presenter = null;
            Action attach = () =>
            {
                if (presenter == null)
                {
                    table.ApplyTemplate();
                    presenter = table.Template.FindName("PART_ColumnHeadersPresenter", table) as FrameworkElement;
                    if (presenter == null)
                        presenter = FindVisualChild<DataGridColumnHeadersPresenter>(table);
                    if (presenter == null)
                        return;
                    presenter.SizeChanged += (sender, args) => Update(presenter, radius);
                }
                Update(presenter, radius);
            };
            if (table.IsLoaded)
                attach();
            table.Loaded += (sender, args) => attach();
            table.SizeChanged += (sender, args) =>
            {
                if (presenter == null)
                    attach();
                else
                    Update(presenter, radius);
            };
        }

        private static void Update(FrameworkElement presenter, double radius)
        {
            double width = presenter.ActualWidth;
            double height = presenter.ActualHeight;
            if (width <= 0 || height <= 0)
            {
                presenter.Clip = null;
                return;
            }
            double r = Math.Min(radius, Math.Min(width, height) / 2);
            var geometry = new StreamGeometry();
            using (StreamGeometryContext context = geometry.Open())
            {
                context.BeginFigure(new Point(r, 0), true, true);
                context.LineTo(new Point(width - r, 0), true, false);
                context.ArcTo(new Point(width, r), new Size(r, r), 0, false, SweepDirection.Clockwise, true, false);
                context.LineTo(new Point(width, height), true, false);
                context.LineTo(new Point(0, height), true, false);
                context.LineTo(new Point(0, r), true, false);
                context.ArcTo(new Point(r, 0), new Size(r, r), 0, false, SweepDirection.Clockwise, true, false);
            }
            geometry.Freeze();
            presenter.Clip = geometry;
        }

        private static T FindVisualChild<T>(DependencyObject parent) where T : DependencyObject
        {
            if (parent == null)
                return null;
            int count = VisualTreeHelper.GetChildrenCount(parent);
            for (int i = 0; i < count; i++)
            {
                DependencyObject child = VisualTreeHelper.GetChild(parent, i);
                var match = child as T;
                if (match != null)
                    return match;
                match = FindVisualChild<T>(child);
                if (match != null)
                    return match;
            }
            return null;
        }
    }
}
