<?php

namespace App\Http\Controllers;

use Prometheus\CollectorRegistry;
use Prometheus\RenderTextFormat;

class MetricsController extends Controller
{
    public function __invoke(CollectorRegistry $registry)
    {
        $text = (new RenderTextFormat())->render($registry->getMetricFamilySamples());

        return response($text, 200, ['Content-Type' => RenderTextFormat::MIME_TYPE]);
    }
}
